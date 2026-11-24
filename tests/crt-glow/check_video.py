"""Check Glow, RGB/Composite, curvature or convergence on the Console138K HDMI converter."""
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("core", choices=("nes", "snes"))
mode = parser.add_mutually_exclusive_group()
mode.add_argument("--signal", dest="test", action="store_const", const="signal", help="verify RGB and Composite profiles")
mode.add_argument("--curve", dest="test", action="store_const", const="curve", help="compare curvature with the flat converter")
mode.add_argument("--convergence", dest="test", action="store_const", const="convergence", help="compare against the curvature build")
parser.set_defaults(test="glow")
parser.add_argument("--frames", type=Path, help="save both test frames with --curve or --convergence")
args = parser.parse_args()
if args.frames and args.test not in ("curve", "convergence"):
    parser.error("--frames requires --curve or --convergence")
top = "tb_" + args.test
core = args.core
repo = Path(__file__).resolve().parents[2]
tree = repo / (core + "tang")
baseline = {"nes": "0191367ef917c2da124927e8644f591f4906d97a",
            "snes": "a185d3df9081f344176898f22852d02cf4837426"}[core]
if args.test=="curve":
    baseline = {"nes":"e2fd97bbdd63a3628b99d0a32e0dcb0843dd8f7b","snes":"64d42834e766761cb98e543f366156bbd02bf252"}[core]
elif args.test=="convergence":
    baseline = {"nes":"7e130c375433886e271cb845cf2d7e95161dc3f0","snes":"ac147bb5bfbce14beb2f74a002e69d0bcbd58732"}[core]
video = "src/nes2hdmi.sv" if core == "nes" else "src/snes2hdmi.v"
filters = "src/iosys/crt_filter.sv"

with tempfile.TemporaryDirectory(prefix="tc-glow-") as tmp:
    work = Path(tmp)
    sources = [Path(__file__).with_name(top+".sv"), tree/video, tree/filters,
               tree/"tests/crt/hdmi_stub.sv", tree/"src/iosys/tc_osd_layer.sv",
               tree/"src/iosys/tc_crt_config.sv", tree/"src/iosys/iosys_bl616.v"]
    for path in (() if args.test=="signal" else (video, filters)):
        original = subprocess.check_output(["git", "-C", str(tree), "show", baseline+":"+path]).decode()
        for old, new in [(core+"2hdmi", "prior_video"), ("crt_filter", "prior_filter"),
                         ("crt_phosphor_mask", "prior_mask"), ("crt_tone_channel", "prior_tone"),
                         ("crt_screen_edges", "prior_edges"), ("crt_chroma_bleed", "prior_bleed"), ("crt_short_glow","prior_glow"), ("crt_curvature","prior_curve")]:
            original = re.sub(r"\b"+old+r"\b", new, original)
        copy = work/("prior_"+Path(path).name)
        copy.write_text(original, encoding="utf-8")
        sources.append(copy)
    if core == "snes":
        sources.extend(tree/p for p in ("src/dual_clk_fifo.v", "src/iosys/tc_crt_bypass.sv",
                                        "src/rom/tc_load_label.sv", "src/usb/usb_game_cdc.sv"))
    # Verilator parses even the vendor-only, deliberately invalid parameter sentinel.
    uart = (tree/"src/iosys/uart_fixed.v").read_text()
    uart = re.sub(r'ASSERTION_ERROR PARAMETER_OUT_OF_RANGE\("[^"]*"\);',
                  'initial $fatal(1,"UART parameter range");', uart)
    (work/"uart_fixed.v").write_text(uart)
    sources.append(work/"uart_fixed.v")
    for data in [*tree.glob("background*.txt"), *tree.glob("crt_*.hex")]:
        shutil.copyfile(data, work/data.name)
    options = ["--timing", "--assert", "-Wno-fatal", "-DSIM", "--top-module", top]
    if core == "snes":
        options.append("-DSNES")
    env = os.environ.copy()
    if os.name == "nt":
        ucrt = Path(os.environ.get("UCRT64_ROOT", "C:/msys64/ucrt64"))
        inc = ucrt/"share/verilator/include"
        env.update(VERILATOR_ROOT=str(inc.parent), TEMP=tmp, TMP=tmp,
                   PATH=str(ucrt/"bin")+os.pathsep+env["PATH"])
        subprocess.run([ucrt/"bin/verilator_bin.exe", "--cc", "--main", *options, *sources],
                       cwd=work, env=env, check=True)
        generated = sorted((work/"obj_dir").glob("*.cpp"))
        runtime = [inc/n for n in ("verilated.cpp", "verilated_threads.cpp", "verilated_timing.cpp")]
        exe = work/"check.exe"
        subprocess.run([ucrt/"bin/g++.exe", "-B"+(ucrt/"bin").as_posix()+"/", "-mconsole", "-std=c++20",
                        "-O2", "-DVL_TIME_CONTEXT", "-Iobj_dir", "-I"+str(inc), "-I"+str(inc/"vltstd"),
                        *generated, *runtime, "-o", str(exe)], cwd=work, env=env, check=True)
    else:
        subprocess.run(["verilator", "--binary", *options, *sources], cwd=work, check=True)
        exe = work/"obj_dir"/("V"+top)
    subprocess.run([exe, *(["+capture"] if args.frames else [])], cwd=work, env=env, check=True)
    if args.frames:
        args.frames.mkdir(parents=True,exist_ok=True)
        for mode in (("aligned","converged") if args.test=="convergence" else ("flat","curve")):
            shutil.copyfile(work/(mode+".ppm"),args.frames/(core+"-"+mode+".ppm"))
