.PHONY: try try-fresh try-installer try-installer-fresh suites dev-vm

try: ; @distro/bench/try.sh
try-fresh: ; @distro/bench/try.sh --fresh
try-installer: ; @distro/bench/try.sh installer $(ISO)
try-installer-fresh: ; @distro/bench/try.sh --fresh installer $(ISO)

suites: ; distro/bench/run-suites.sh $(SUITE)
dev-vm: ; distro/bench/dev-vm.sh $(ARGS)
