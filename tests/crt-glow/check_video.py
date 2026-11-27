"""Check optional CRT effects and signal modes on the Console138K HDMI converter."""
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
mode.add_argument("--ntsc", dest="test", action="store_const", const="ntsc", help="verify sampled NTSC against the convergence build")
mode.add_argument("--bloom", dest="test", action="store_const", const="bloom", help="verify 2D Bloom against native convolution and the previous NTSC output")
mode.add_argument("--persistence",dest="test",action="store_const",const="persistence",help="verify temporal decay against native RGB history and the Bloom release")
mode.add_argument("--spot",dest="test",action="store_const",const="spot",help="compare beam spot with the 77143a6 HDMI output")
mode.add_argument("--display",dest="test",action="store_const",const="display",help="verify the current display extension against its preceding release")
parser.add_argument("--revision",type=int,default=1)
parser.add_argument("--previous",help="reference core commit for --display or --equivalence")
mode.add_argument("--equivalence",dest="test",action="store_const",const="equivalence",help="compare NES HDMI pixels to the NES commit given by --previous")
parser.set_defaults(test="glow")
parser.add_argument("--frames", type=Path, help="save comparison frames with --curve, --convergence or --ntsc/--bloom/--persistence/--spot")
args = parser.parse_args()
if args.frames and args.test not in ("curve", "convergence", "ntsc", "bloom","persistence","spot","display"):
    parser.error("--frames requires --curve, --convergence or --ntsc/--bloom/--persistence/--spot")
top = "tb_" + args.test
core = args.core
repo = Path(__file__).resolve().parents[2]
tree = repo / (core + "tang")
baseline = {"nes": "0191367ef917c2da124927e8644f591f4906d97a",
            "snes": "a185d3df9081f344176898f22852d02cf4837426"}[core]
if args.test in ("display","equivalence"):
    if not args.previous:parser.error("comparison requires --previous")
    if args.test=="equivalence" and core!="nes":parser.error("--equivalence requires nes")
    baseline=args.previous
elif args.test=="spot":
    baseline={"nes":"ab34d052a2ea6733b0ada665067b89700928f25e","snes":"20c94c9d96787a21ec3c3a60d2d38f199c2ec3c3"}[core]
elif args.test=="curve":
    baseline = {"nes":"e2fd97bbdd63a3628b99d0a32e0dcb0843dd8f7b","snes":"64d42834e766761cb98e543f366156bbd02bf252"}[core]
elif args.test=="convergence":
    baseline = {"nes":"7e130c375433886e271cb845cf2d7e95161dc3f0","snes":"ac147bb5bfbce14beb2f74a002e69d0bcbd58732"}[core]
elif args.test=="ntsc":
    baseline = {'nes': 'e51021aadcc2bbe95dccf08eb0fcee66f5c6c895', 'snes': 'e403f8b0c3ce4ca73b2aea79afb644166e4af357'}[core]
elif args.test=="persistence":
    baseline={"nes":"c23a4ca77519f55e8c7b7f18e844f5f40a271986","snes":"b002d63f606c2b35ffc08624563209ce69565780"}[core]
elif args.test=="bloom":
    baseline = {"nes":"f44e5cac57ee0dc9d52d33ef960a9f6935606031","snes":"c22e55f37490c261d68f17b26f9a86ae00040deb"}[core]
video = "src/nes2hdmi.sv" if core == "nes" else "src/snes2hdmi.v"
filters = "src/iosys/crt_filter.sv"

with tempfile.TemporaryDirectory(prefix="tc-glow-") as tmp:
    work = Path(tmp)
    sources = [Path(__file__).with_name(top+".sv"), tree/video, tree/filters, tree/"src/iosys/crt_persistence.sv", tree/("src/iosys/crt_bloom_live.sv" if core=="nes" else "src/iosys/crt_bloom.sv"),
               tree/"tests/crt/hdmi_stub.sv", tree/"src/iosys/tc_osd_layer.sv",
               tree/"src/iosys/tc_crt_config.sv", tree/"src/iosys/iosys_bl616.v"]
    if args.test=="bloom":
        sources.append(Path(__file__).with_name("tb_bloom_live.sv" if core=="nes" else "tb_bloom_field.sv"))
    prior_paths=[video,filters]
    if args.test in ("spot","display","equivalence"):prior_paths.append("src/iosys/crt_persistence.sv")
    for path in (() if args.test=="signal" else prior_paths):
        original = subprocess.check_output(["git", "-C", str(tree), "show", baseline+":"+path]).decode()
        renames = [(core+"2hdmi", "prior_video"), ("crt_filter", "prior_filter"),
                         ("crt_phosphor_mask", "prior_mask"), ("crt_tone_channel", "prior_tone"),
                         ("crt_screen_edges", "prior_edges"), ("crt_chroma_bleed", "prior_bleed"), ("crt_short_glow","prior_glow"), ("crt_curvature","prior_curve"), ("crt_convergence","prior_convergence"), ("crt_ntsc_composite","prior_ntsc")]
        if args.test in ("spot","display","equivalence"):
            renames.append(("crt_persistence","prior_persistence"))
        for old,new in renames:
            original = re.sub(r"\b"+old+r"\b", new, original)
        copy = work/("prior_"+Path(path).name)
        copy.write_text(original, encoding="utf-8")
        sources.append(copy)
        if args.test=="ntsc" and path==video:
            # Same verified converter and effects, with its framebuffer colour
            # supplied by an independent composite model in the testbench.
            model = original.replace("module prior_video", "module oracle_video")
            model = model.replace("input [31:0] overscan_widths", "input [23:0] oracle_rgb, input [31:0] overscan_widths")
            if core=="nes":
                model = model.replace("NES_PALETTE[mem_portB_rdata]", "oracle_rgb")
            else:
                model, count = re.subn(r"wire \[23:0\] game_rgb_raw=\{[^;]+;", "wire [23:0] game_rgb_raw=oracle_rgb;", model)
                assert count==1
            oracle = work/("oracle_"+Path(path).name)
            oracle.write_text(model, encoding="utf-8")
            sources.append(oracle)
        if args.test=="persistence" and path==video:
            # Drive the previous release's downstream effects with the independent
            # temporal oracle, preserving its native fetch schedule and Bloom.
            model=original.replace("module prior_video","module oracle_video")
            model=model.replace("input [31:0] overscan_widths","input [23:0] oracle_rgb, input [31:0] overscan_widths")
            model=model.replace(".rgb_in(source_rgb)",".rgb_in(oracle_rgb)").replace("& source_rgb)","& oracle_rgb)").replace("game_rgb_crt=source_rgb","game_rgb_crt=oracle_rgb")
            if core=="nes":
                model,n=re.subn(r"wire \[23:0\] direct_rgb=.*?;", "wire [23:0] direct_rgb=({24{raw_palette_or_ntsc || raw_bloom}} & oracle_rgb);",model,flags=re.S)
                assert n==1
            oracle=work/("oracle_"+Path(path).name)
            oracle.write_text(model,encoding="utf-8")
            sources.append(oracle)
        if args.test=="bloom" and path==video:
            model = original.replace("module prior_video","module oracle_video")
            model = model.replace("input [31:0] overscan_widths","input [23:0] oracle_rgb, input [31:0] overscan_widths")
            model = model.replace(".rgb_in(decoded_rgb)",".rgb_in(oracle_rgb)").replace("& decoded_rgb)","& oracle_rgb)").replace("game_rgb_crt=decoded_rgb","game_rgb_crt=oracle_rgb")
            oracle=work/("oracle_"+Path(path).name)
            oracle.write_text(model,encoding="utf-8")
            sources.append(oracle)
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
    if args.test=="display":
        options.extend(["-DDISPLAY_REV="+str(args.revision),"-DDISPLAY_TEST_"+str(args.revision)])
        if args.revision>1:options.append("-DHAS_PREVIOUS_DISPLAY")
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
        frames={"display":("display-off","display-on","display-ref"),"spot":("spot-off","spot-on"),"persistence":tuple("decay"+str(i) for i in range(6)),"bloom":("off","glow","bloom","both"),"ntsc":("composite","ntsc-a","ntsc-b"), "convergence":("aligned","converged"), "curve":("flat","curve")}
        for mode in frames[args.test]:
            shutil.copyfile(work/(mode+".ppm"),args.frames/(core+"-"+mode+".ppm"))
