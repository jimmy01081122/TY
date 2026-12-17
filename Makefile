# CollSwitch-RV Fully Containerized Open-Source Research Makefile
# Every tool runs strictly inside Docker containers mounting $(CURDIR) -> /workspace.

UID_GID := $(shell id -u):$(shell id -g)
SIM_IMG := collswitch-sim:latest
TEX_IMG := collswitch-tex:latest
EDA_IMG := openroad/orfs:latest

.PHONY: all docker-build rtl-verify sim-all pnr-all figures papers clean

all: rtl-verify sim-all pnr-all figures papers

docker-build:
	docker pull $(EDA_IMG)
	docker build -t $(SIM_IMG) docker/sim
	docker build -t $(TEX_IMG) docker/tex

rtl-verify:
	docker run --rm -u $(UID_GID) -v $(CURDIR):/workspace $(SIM_IMG) bash -c \
		"mkdir -p sim/build && \
		 verilator --lint-only -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNUSEDSIGNAL --top-module collswitch_rv_top rtl/vc_fifo.v rtl/input_port_vc.v rtl/mpre_dawfa.v rtl/cgt_regs.v rtl/rv32i_fmc.v rtl/st_oat.v rtl/switch_crossbar.v rtl/collswitch_rv_top.v && \
		 iverilog -g2005 -o sim/build/tb_collswitch_rv.vvp rtl/vc_fifo.v rtl/input_port_vc.v rtl/mpre_dawfa.v rtl/cgt_regs.v rtl/rv32i_fmc.v rtl/st_oat.v rtl/switch_crossbar.v rtl/collswitch_rv_top.v tb/tb_collswitch_rv.v && \
		 vvp sim/build/tb_collswitch_rv.vvp"

sim-all:
	docker run --rm -u $(UID_GID) -v $(CURDIR):/workspace $(SIM_IMG) python3 tb/verify_dawfa_permutations.py
	docker run --rm -u $(UID_GID) -v $(CURDIR):/workspace $(SIM_IMG) python3 sim/chiplet_fabric_sim.py

pnr-all:
	docker run --rm -v $(CURDIR):/workspace $(EDA_IMG) /workspace/pnr/run_orfs.sh baseline_vc_switch_top
	docker run --rm -v $(CURDIR):/workspace $(EDA_IMG) /workspace/pnr/run_orfs.sh collswitch_rv_top
	docker run --rm -v $(CURDIR):/workspace $(EDA_IMG) /workspace/pnr/run_orfs.sh perport_fp32_switch_top

figures:
	docker run --rm -u $(UID_GID) -e MPLCONFIGDIR=/tmp -v $(CURDIR):/workspace $(SIM_IMG) bash -c \
		"dot -Tpng -Gdpi=300 docs/mindmap.dot -o docs/mindmap.png && \
		 dot -Tpdf docs/mindmap.dot -o docs/mindmap.pdf && \
		 python3 scripts/gen_diagrams_and_plots.py && \
		 python3 scripts/gen_vlsi_metrics_tex.py"

papers:
	docker run --rm -u $(UID_GID) -v $(CURDIR):/workspace $(TEX_IMG) bash -c \
		"cd /workspace/paper/en && pdflatex -interaction=nonstopmode main.tex && bibtex main && pdflatex -interaction=nonstopmode main.tex && pdflatex -interaction=nonstopmode main.tex && cp main.pdf CollSwitch_RV_IEEE_EN.pdf"
	docker run --rm -u $(UID_GID) -v $(CURDIR):/workspace $(TEX_IMG) bash -c \
		"cd /workspace/paper/zh && xelatex -interaction=nonstopmode main.tex && bibtex main && xelatex -interaction=nonstopmode main.tex && xelatex -interaction=nonstopmode main.tex && cp main.pdf CollSwitch_RV_IEEE_ZH.pdf"
