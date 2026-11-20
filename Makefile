.PHONY: test test-servers test-all

# the suites that need no language server
test:
	@tests/run.sh

# the suites that need gopls and rust-analyzer (see tests/bench.lua)
test-servers:
	@tests/run.sh --servers

test-all:
	@tests/run.sh --all
