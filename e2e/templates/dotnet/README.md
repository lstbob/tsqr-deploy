# Template: .NET e2e project

This template is a Reqnroll e2e project for one .NET service. It calls the stack through the gateway with `HttpClient`.

## Copy the template

1. Copy this folder to `tests/TSQR.<Name>.E2E/` in the service repo.
2. Rename `TSQR.__NAME__.E2E.csproj` to `TSQR.<Name>.E2E.csproj`.
3. In all files, replace `__NAME__` with `<Name>`.
4. In `Features/Smoke.feature`, replace `__HEALTH_PATH__` with the health path of the service (for example `/api/auth/health`).
5. Add the project to the solution with `dotnet sln add tests/TSQR.<Name>.E2E`.
6. Delete this `README.md` from the copy.

## Run the tests

1. Start the stack with `tsqr-deploy/e2e/stack-up.sh`. Export the `BISHOP_ENV` lines it prints.
2. Run `dotnet test --filter Category=e2e`.
3. Stop the stack with `tsqr-deploy/e2e/stack-down.sh`.

## Rules

- Tag each scenario with `@e2e`. Reqnroll turns the tag into `Category=e2e`.
- The service unit test run uses `--filter Category!=e2e`.
- `TSQR_BASE_URL` is required. `TSQR_ADMIN_EMAIL` and `TSQR_ADMIN_PASSWORD` are optional.
