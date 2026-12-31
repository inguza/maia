#

All tests are supposed to be executed with an user that do not have any
configuration in home scope or in the workspace scope for maia itself.

## Run all tests

test/run_all.sh

## Run a specific test suite

test/test_<suitename>.sh

## Dry run

DRYRUN=true bash test/test_<suitename>.sh

## Verbose mode

VERBOSE=true bash test/test_<suitename>.sh

or

VERBOSE=cmdmode test/test_<suitename>.sh

## Regenerate expected output

REGENERATE=true test/test_<suitename>.sh

or for all tests

REGENERATE=true test/run_all.sh

## Debuging enabled

DEBUG=true test/test_<suitename>.sh

## Areas with test coverage

- config
- fileset
- file
- session
- workspace
- user
- system
- home
- snippet
- send
- history
- change
- count

The following internal tools are partially covered by indirect tests.
- extract.pl (session, file and combined)

## Areas lacking coverage

- api
- history compact
- history hide
- history unhide
- file-change followed by apply (it is however the most common thing so it will be catched very quickly)
- approve (except two tests in various tools test)
- gui
- token

## Configuration lacking coverage (not a full list)

- reasoning_context

## Areas that test with legacy OPENAI_CHAT_COMPLETIONS
- parse_apply_flow
- send_history

Chat and interative would require to write some wrapper which is a little tricky.

## Release packaging testing

cd ..
maia/test/maint/compare-maia-release.sh maia-<version>

The verdict should be PASS

## Compare expected helper

test/compare-expected.sh test/<testsuitename>/expected

## What to test when

1) Instructions update
   - combined

2) Explore output
   - combined
   - explore_common
