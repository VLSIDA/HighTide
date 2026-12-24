#!/usr/bin/env python3
"""
Generate a placeholder LEF + LIB for the Xilinx PCIe hard-IP blackbox
(`pcie_us` / `pcie_s7`) instantiated by litepcie's `gen.py`.

OpenROAD's synth_odb step needs a LEF master for every blackbox in the
netlist; this script extracts the port list (names + widths) from the
auto-generated stub Verilog (gen_phy_stub.py output) and lays the pins
out on a fixed-size hard macro.  The dimensions are a rough guess —
real Xilinx UltraScale+ PCIe Gen3 x4 hard IP sits around 0.5 mm² in
16 nm, so we pick 200 µm × 200 µm here as a placeholder.

Usage: gen_phy_lef.py <stub.v> --platform asap7 --out-lef <lef> --out-lib <lib> \
           --platforms-dir <ORFS flow/platforms>

The companion .lib is similarly a stub: each input is a non-timing
input pin; each data output is registered on `user_clk`, copying the
clock-to-output arc of the platform's reference flop (REF_FLOPS). The block
has no GDS body.
"""

import argparse
import re
import sys
from pathlib import Path


# Per-platform LEF parameters chosen so generated pin centers land on the
# platform's M4 (or equivalent) track grid.  The track offsets/pitches come
# from each platform's openRoad/make_tracks.tcl (or pin pitches reported in
# the BSG FakeRAM configs).  See gen_phy_lef.py header for context.
#
#   pin_layer:   horizontal-routing pin layer to use for IO pins
#   pin_w_um:    pin width along the y-direction (height of the pin RECT)
#   pin_ext_um:  how far the pin extends into the macro along x
#   track_off_um, track_pitch_um:  y-track grid for `pin_layer`
#   pin_stride:  number of tracks between consecutive bit-pins
#   size_um:     macro outline (snapped to grid_um)
#   grid_um:     manufacturing grid
PLATFORMS = {
    # asap7: M4 routes horizontal → pins on left/right edges land on horizontal
    # tracks at y = 0.012 + N*0.048.  Pin stride 2 (pitch 0.096) needs ~62 µm
    # for the 651-per-edge pin column; 80 µm is the smallest tested size that
    # still leaves the resizer comfortable room around the macro.
    "asap7": {
        "size_um":     (80.0, 80.0),
        "pin_layer":   "M4",
        "pin_w_um":    0.024,
        "pin_ext_um":  0.072,
        "track_off_um":   0.012,
        "track_pitch_um": 0.048,
        "pin_stride":  2,
        "grid_um":     0.001,
    },
    # nangate45: metal4 is VERTICAL → use metal3 (horizontal) for L/R edge pins.
    # metal3 track grid from make_tracks.tcl: y_offset 0.07, y_pitch 0.19.
    # Stride 2 (pitch 0.38) gives the access-point algorithm room between pins;
    # stride 1 hit DRT-0419 warnings and a non-converging repair_timing loop.
    "nangate45": {
        "size_um":     (280.0, 280.0),
        "pin_layer":   "metal3",
        "pin_w_um":    0.07,
        "pin_ext_um":  0.38,
        "track_off_um":   0.07,
        "track_pitch_um": 0.19,
        "pin_stride":  2,
        "grid_um":     0.005,
    },
    # sky130hd: met4 is VERTICAL → use met3 (horizontal).
    # met3 track grid: y_offset 0.34, y_pitch 0.68.  Stride 1 produced
    # `DRT-0073 No access point for pcie_us/...` because pitch = track pitch
    # left no via-drop room; stride 2 needs 885 µm per edge for 651 pins so
    # the macro must be ≥ 900 µm tall.
    "sky130hd": {
        "size_um":     (1000.0, 1000.0),
        "pin_layer":   "met3",
        "pin_w_um":    0.30,
        "pin_ext_um":  0.68,
        "track_off_um":   0.34,
        "track_pitch_um": 0.68,
        "pin_stride":  2,
        "grid_um":     0.005,
    },
}


def parse_stub_ports(stub_v: Path):
    """Yield (direction, name, width) for every port in the (* blackbox *) stub."""
    text = stub_v.read_text()
    # Match e.g. `input  [7:0] foo,` or `output bar);`
    port_re = re.compile(
        r"^\s*(input|output)\s*(?:\[(\d+):(\d+)\])?\s+(\w+)\s*[,)]",
        re.MULTILINE,
    )
    for d, hi, lo, name in port_re.findall(text):
        w = (int(hi) - int(lo) + 1) if hi else 1
        yield d, name, w


def snap(v, grid):
    return round(v / grid) * grid


def clock_pin_first(lef: str, pin: str = "user_clk") -> str:
    """Move the `pin` PIN block ahead of every other PIN (geometry unchanged).

    OpenROAD CTS latency balancing (LatencyBalancer::buildGraph, 19d21ae0)
    walks the clock root's instance through dbInst::getFirstOutput(); when
    the root is this macro's user_clk, the first output in master order was
    cfg_current_speed[0], so the walk followed a data net and balancing
    inserted 0 delay buffers (sky130hd hold miss, 2026-12-24). Declaring
    user_clk first makes getFirstOutput() return the clock pin.
    """
    m = re.search(r"^  PIN %s\n.*?^  END %s\n" % (re.escape(pin), re.escape(pin)), lef, re.M | re.S)
    if not m:
        return lef
    block = m.group(0)
    lef = lef[:m.start()] + lef[m.end():]
    first = re.search(r"^  PIN ", lef, re.M)
    return lef[:first.start()] + block + lef[first.start():]


def emit_lef(module, ports, params) -> str:
    sx, sy = params["size_um"]
    layer  = params["pin_layer"]
    pw     = params["pin_w_um"]
    pe     = params["pin_ext_um"]
    grid   = params["grid_um"]
    t_off  = params["track_off_um"]
    t_p    = params["track_pitch_um"]
    stride = params["pin_stride"]
    pitch  = t_p * stride  # y-distance between consecutive bit-pins

    # Flatten the (name, dir) port list into bit-level pins.
    bit_pins = []
    for d, name, w in ports:
        if w == 1:
            bit_pins.append((d, name))
        else:
            for i in range(w):
                bit_pins.append((d, f"{name}[{i}]"))

    # Distribute bit-pins evenly around the left/right edges; reserve top/bottom
    # for power.  Half on the left (any direction), half on the right.
    n = len(bit_pins)
    half = (n + 1) // 2
    left  = bit_pins[:half]
    right = bit_pins[half:]

    # Tracks available on each edge between pitch-margin top and bottom.
    margin    = 2 * pitch
    usable    = sy - 2 * margin
    n_tracks  = int(usable // pitch)
    if max(len(left), len(right)) > n_tracks:
        sys.exit(f"macro too small: {n_tracks} tracks per edge < "
                 f"{max(len(left), len(right))} pins per edge")

    lines = []
    lines.append("VERSION 5.7 ;")
    lines.append('BUSBITCHARS "[]" ;')
    lines.append(f"MACRO {module}")
    lines.append("  CLASS BLOCK ;")
    lines.append(f"  FOREIGN {module} 0 0 ;")
    lines.append("  SYMMETRY X Y R90 ;")
    lines.append(f"  SIZE {snap(sx, grid):.3f} BY {snap(sy, grid):.3f} ;")

    def emit_pin(direction, full_name, x0, y_center):
        # Snap pin center to nearest track, then build a width=pw RECT around it.
        nearest_k = round((y_center - t_off) / t_p)
        yc        = t_off + nearest_k * t_p
        y0        = snap(yc - pw / 2, grid)
        y1        = snap(yc + pw / 2, grid)
        x0s       = snap(x0, grid)
        x1s       = snap(x0 + pe, grid)
        lines.append(f"  PIN {full_name}")
        lines.append(f"    DIRECTION {'INPUT' if direction == 'input' else 'OUTPUT'} ;")
        lines.append("    USE SIGNAL ;")
        lines.append("    PORT")
        lines.append(f"      LAYER {layer} ;")
        lines.append(f"      RECT {x0s:.3f} {y0:.3f} {x1s:.3f} {y1:.3f} ;")
        lines.append("    END")
        lines.append(f"  END {full_name}")

    def emit_edge(pins_list, edge_x):
        # Place pin i at y = margin + i*pitch (one pin per `stride` tracks).
        for i, (d, n) in enumerate(pins_list):
            y = margin + i * pitch
            emit_pin(d, n, edge_x, y)

    emit_edge(left,  0.0)
    emit_edge(right, sx - pe)

    lines.append(f"END {module}")
    lines.append("")
    lines.append("END LIBRARY")
    return "\n".join(lines) + "\n"


# Reference flop whose clock-to-output timing the pcie_us data outputs copy
# (2026-12-23): the hard IP registers its outputs on user_clk, so each output
# gets the CK->Q arc, transition tables and max_capacitance of the platform's
# own smallest flop at the corner the flow times. Paths are relative to ORFS
# flow/platforms.
REF_FLOPS = {
    "asap7": ("asap7/lib/NLDM/asap7sc7p5t_SEQ_RVT_TT_nldm_220123.lib",
              "DFFHQNx1_ASAP7_75t_R", "QN", "CLK"),
    "nangate45": ("nangate45/lib/NangateOpenCellLibrary_typical.lib",
                  "DFF_X1", "Q", "CK"),
    "sky130hd": ("sky130hd/lib/sky130_fd_sc_hd__tt_025C_1v80.lib",
                 "sky130_fd_sc_hd__dfxtp_1", "Q", "CLK"),
}
CLOCK_OUT = "user_clk"

_UNIT = {"fs": 1e-15, "ps": 1e-12, "ns": 1e-9, "us": 1e-6,
         "ff": 1e-15, "pf": 1e-12, "nf": 1e-9}


def _block(text, header_re, start=0):
    """Return (begin, end) of the first `header { ... }` group after start."""
    m = re.compile(header_re).search(text, start)
    if not m:
        return None
    i = text.index("{", m.end() - 1)
    depth = 0
    for j in range(i, len(text)):
        if text[j] == "{":
            depth += 1
        elif text[j] == "}":
            depth -= 1
            if depth == 0:
                return m.start(), j + 1
    raise ValueError("unbalanced liberty braces")


def load_ref_flop(platforms_dir, platform):
    """Units, table templates, arc and max_capacitance of the reference flop."""
    rel, cell, out_pin, clk_pin = REF_FLOPS[platform]
    text = (Path(platforms_dir) / rel).read_text()
    tu = re.search(r'time_unit\s*:\s*"1\s*(\w+)"', text).group(1).lower()
    cu = re.search(r'capacitive_load_unit\s*\(\s*1[.0]*\s*,\s*"?(\w+)"?\s*\)',
                   text).group(1).lower()
    cb = _block(text, r'cell\s*\(\s*"?%s"?\s*\)\s*\{' % re.escape(cell))
    ctext = text[cb[0]:cb[1]]
    pb = _block(ctext, r'pin\s*\(\s*"?%s"?\s*\)\s*\{' % re.escape(out_pin))
    ptext = ctext[pb[0]:pb[1]]
    arc = None
    pos = 0
    while True:
        tb = _block(ptext, r'timing\s*\(\s*\)\s*\{', pos)
        if not tb:
            break
        t = ptext[tb[0]:tb[1]]
        if (re.search(r'related_pin\s*:\s*"?%s"?\s*;' % clk_pin, t)
                and re.search(r'timing_type\s*:\s*"?rising_edge"?', t)):
            arc = t
            break
        pos = tb[1]
    if arc is None:
        sys.exit(f"no {clk_pin}->{out_pin} rising_edge arc in {cell}")
    arc = re.sub(r'related_pin\s*:\s*"?%s"?\s*;' % clk_pin,
                 f'related_pin : "{CLOCK_OUT}";', arc)
    # Inverting flops (asap7 QN) are negative_unate on the data; the stub
    # output is the register value itself, so drop the sense.
    arc = re.sub(r'\n\s*timing_sense\s*:[^;]*;', "", arc)
    templates = []
    for name in sorted(set(re.findall(r'(?:cell_rise|cell_fall|rise_transition|fall_transition)\s*\(\s*"?(\w+)"?\s*\)', arc))):
        if name == "scalar":
            continue
        b = _block(text, r'lu_table_template\s*\(\s*"?%s"?\s*\)\s*\{' % name)
        templates.append(text[b[0]:b[1]])
    mc = re.search(r'max_capacitance\s*:\s*([0-9.eE+-]+)', ptext)
    return {
        "time_unit": tu, "cap_unit": cu, "templates": templates,
        "arc": arc, "max_cap": mc.group(1) if mc else None,
        "source": f"{cell} {clk_pin}->{out_pin} from {rel}",
    }


def emit_lib(module, ports, ref) -> str:
    """Stub liberty: inputs are direction=input; data outputs are functionless
    and registered on `user_clk` (reference-flop CK->Q arc); clock-source
    outputs are tagged `clock : true`.

    An earlier draft set every output to `function : "0"` (data outputs kept
    it until 2026-12-23, so STA treated them as tie-low and the resizer never
    buffered nets such as `rst`), which made STA
    fold `pcie_us/user_clk` (the clock that drives the entire `pcie` clock
    domain inside litepcie_core) to a constant — every downstream flop
    became "no clock" and the design lost all register-to-register paths
    (and the floorplan-time metrics STA segfaults on the constant-tied
    clock pin).  Tag the clock-source outputs so the SDC can hang a
    `create_clock` off them.
    """
    # pcie_us outputs that drive a real clock net inside litepcie_core.
    # `user_clk` is the dominant one — it clocks the AXI-Stream / DMA
    # datapath flops.  Tagged so the SDC can attach a `create_clock`.
    CLOCK_OUTPUTS = {"user_clk", "int_qpll1outclk_out", "int_qpll1outrefclk_out"}

    def out_lines(ind):
        out = []
        if ref["max_cap"]:
            out.append(f"{ind}max_capacitance : {ref['max_cap']};")
        out.extend(ind + l.strip() for l in ref["arc"].splitlines())
        return out
    lines = []
    lines.append(f"library({module}_lib) {{")
    lines.append("  technology(cmos);")
    lines.append("  delay_model : table_lookup;")
    # Units follow the reference flop's library so its tables copy verbatim;
    # the stub's own values (1 fF inputs, 1 ns default max transition) are
    # converted into them.
    t_scale = 1e-9 / _UNIT[ref["time_unit"]]
    c_scale = 1e-15 / _UNIT[ref["cap_unit"]]
    in_cap = f"{c_scale:g}"
    lines.append(f"  /* outputs: {ref['source']} */")
    lines.append(f"  time_unit : \"1{ref['time_unit']}\";")
    lines.append("  voltage_unit : \"1V\";")
    lines.append("  current_unit : \"1mA\";")
    lines.append("  pulling_resistance_unit : \"1kohm\";")
    lines.append(f"  capacitive_load_unit (1.0, {ref['cap_unit']});")
    lines.append(f"  default_max_transition : {t_scale:g};")
    lines.append(f"  default_input_pin_cap : {in_cap};")
    lines.append("  default_output_pin_cap : 0.0;")
    for t in ref["templates"]:
        lines.append("  " + t)
    lines.append(f"  cell({module}) {{")
    lines.append("    interface_timing : true;")
    lines.append("    dont_use : true;")
    lines.append("    dont_touch : true;")
    lines.append("    is_macro_cell : true;")
    for d, name, w in ports:
        if w == 1:
            lines.append(f"    pin({name}) {{")
            lines.append(f"      direction : {d};")
            if d == "input":
                lines.append(f"      capacitance : {in_cap};")
            elif name in CLOCK_OUTPUTS:
                lines.append("      clock : true;")
            else:
                lines.extend(out_lines("      "))
            lines.append("    }")
        else:
            lines.append(f"    bus({name}) {{")
            lines.append("      bus_type : bus_type_default;")
            lines.append(f"      direction : {d};")
            for i in range(w):
                lines.append(f"      pin({name}[{i}]) {{")
                lines.append(f"        direction : {d};")
                if d == "input":
                    lines.append(f"        capacitance : {in_cap};")
                else:
                    lines.extend(out_lines("        "))
                lines.append("      }")
            lines.append("    }")
    lines.append("  }")
    lines.append("}")
    return "\n".join(lines) + "\n"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("stub_v")
    ap.add_argument("--module", default="pcie_us")
    ap.add_argument("--platform", required=True, choices=list(PLATFORMS))
    ap.add_argument("--out-lef", required=True)
    ap.add_argument("--out-lib", required=True)
    ap.add_argument("--platforms-dir", required=True,
                    help="ORFS flow/platforms (reference flop libraries)")
    # Bus widths in liberty must match a default bus_type; emit a tiny header
    # for it so OpenSTA accepts buses without a project-wide definition.
    args = ap.parse_args()

    params = PLATFORMS[args.platform]
    ports = list(parse_stub_ports(Path(args.stub_v)))
    if not ports:
        sys.exit("no ports found in stub")

    Path(args.out_lef).write_text(clock_pin_first(emit_lef(args.module, ports, params)))
    # Prepend a bus_type definition to the lib so the bus() blocks parse.
    bus_widths = sorted({w for _, _, w in ports if w > 1})
    lib_body = emit_lib(args.module, ports,
                        load_ref_flop(args.platforms_dir, args.platform))
    # Inject bus_type definitions before the first cell().
    bus_defs = []
    for w in bus_widths:
        bus_defs.append("  type(bus_type_default) {")
        bus_defs.append("    base_type : array;")
        bus_defs.append("    data_type : bit;")
        bus_defs.append(f"    bit_width : {w};")
        bus_defs.append(f"    bit_from  : {w - 1};")
        bus_defs.append("    bit_to    : 0;")
        bus_defs.append("    downto    : true;")
        bus_defs.append("  }")
    if bus_defs:
        # Pop in a single definition (max width); per-bus mismatches would
        # need richer types but ORFS only inspects names, not widths.
        max_w = max(bus_widths)
        bus_defs = [
            "  type(bus_type_default) {",
            "    base_type : array;",
            "    data_type : bit;",
            f"    bit_width : {max_w};",
            f"    bit_from  : {max_w - 1};",
            "    bit_to    : 0;",
            "    downto    : true;",
            "  }",
        ]
        lib_body = lib_body.replace(
            f"  cell({args.module})",
            "\n".join(bus_defs) + f"\n  cell({args.module})",
            1,
        )
    Path(args.out_lib).write_text(lib_body)
    print(f"Wrote {args.out_lef} and {args.out_lib} ({len(ports)} ports, "
          f"{sum(w for _, _, w in ports)} bit-pins)")


if __name__ == "__main__":
    main()
