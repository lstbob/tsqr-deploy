# Requirements

- REQ-1 (optional): Where a caller sets the input e2e to true, the shared CI workflows shall run an e2e job that needs the build-test job.
- REQ-2 (event): When the e2e job runs, the shared CI workflows shall start a fresh isolated stack with e2e/stack-up.sh and export its BISHOP_ENV lines to the job environment.
- REQ-3 (event): When the e2e job starts the stack, the shared CI workflows shall build the service under test from the caller's checkout and the other services from their develop branch.
- REQ-4 (event): When the e2e job runs the tests, the shared CI workflows shall run only the e2e project or the Playwright directory that the caller gives in e2e-project.
- REQ-5 (unwanted): If a caller does not set the input e2e, then the shared CI workflows shall skip the e2e job and run the build-test job as before.
- REQ-6 (unwanted): If the e2e tests fail, then the shared CI workflows shall still run e2e/stack-down.sh.
- REQ-7 (event): When the e2e job ends, the shared CI workflows shall upload the test results and the service logs as artifacts.
- REQ-8 (event): When the e2e job prepares the stack, the shared CI workflows shall generate an env file that has no placeholder value and is readable only by its owner.
