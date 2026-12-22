.PHONY: try try-fresh suites dev-vm

try: ; @distro/bench/try.sh $(ISO)
try-fresh: ; @distro/bench/try.sh --fresh $(ISO)

suites: ; distro/bench/run-suites.sh $(SUITE)
dev-vm: ; distro/bench/dev-vm.sh $(ARGS)
