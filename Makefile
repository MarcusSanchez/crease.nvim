.PHONY: test test-bench test-all selftest

# the runner tested on suites written to go wrong, then the suites that need
# nothing but Neovim
test: selftest
	@tests/run.sh

# the suites that need language servers or parsers (see tests/bench.lua)
test-bench:
	@tests/run.sh --bench

test-all: selftest
	@tests/run.sh --all

selftest:
	@tests/selftest.sh
