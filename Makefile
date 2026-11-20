.PHONY: test test-bench test-all

# the suites that need nothing but Neovim
test:
	@tests/run.sh

# the suites that need language servers or parsers (see tests/bench.lua)
test-bench:
	@tests/run.sh --bench

test-all:
	@tests/run.sh --all
