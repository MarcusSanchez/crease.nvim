.PHONY: test test-bench test-all selftest quick

# the runner tested on suites written to go wrong, then the suites that need
# nothing but Neovim
test: selftest
	@tests/run.sh

# a round for while working: the suites that take a few seconds each, half
# a minute together. Not the whole: `make test` is, before anything is
# given out.
quick:
	@tests/run.sh setup help readme layout health standin languages ranges rules folds expr claim reread chains toggle sessions caret keys flash_wiring line line_colours line_kept line_diagnostics signs cells drawn foldtext helpers

# the suites that need language servers or parsers (see tests/bench.lua)
test-bench:
	@tests/run.sh --bench

test-all: selftest
	@tests/run.sh --all

selftest:
	@tests/selftest.sh
