# E2E stack scripts

These scripts start an isolated stack for an end-to-end (e2e) test run. Each service runs only its own e2e tests against the stack.

## Scripts

| Script | Purpose |
|---|---|
| `stack-up.sh` | Builds and starts the stack with Docker Compose. It prints the `BISHOP_ENV` lines. |
| `stack-down.sh` | Removes the containers and volumes. It never fails. |
| `ci-prepare.sh <stack-dir> <env-file>` | Clones each missing service repo from `develop` and writes an env file without placeholder values. The file has mode 600. It also writes `<env-file-name>.jwt-private.pem` next to the env file with mode 444; `JWT_PRIVATE_KEY_FILE` names it. |
| `run-checks.sh` | Runs the own checks of this repo in `checks/`. It needs `TSQR_BASE_URL`. |

Each `BISHOP_ENV NAME=value` line that `stack-up.sh` prints gives one environment variable, for example `TSQR_BASE_URL`. See the section "End-to-end stack" in `../README.md` for the full list.

`stack-up.sh` creates the e2e admin for each run with a random password. It prints `TSQR_ADMIN_EMAIL` and `TSQR_ADMIN_PASSWORD` as `BISHOP_ENV` lines. In GitHub Actions the password is masked. The tests read both variables; the template has no default password.

The e2e stack has a mail catcher ([Mailpit](https://mailpit.axllent.org)). autheo and identity send every email to it, so no email leaves the stack. `TSQR_MAIL_URL` is its address. `GET /api/v1/search?query=to:<address>` finds an email and `GET /api/v1/message/<id>` returns its text. The normal stack in `docker-compose.yml` has no mail catcher.

## Use from the shared CI workflows

The workflows `dotnet-ci.yml` and `node-ci.yml` have an optional `e2e` job. The job needs the `build-test` job. It runs only if the caller sets `e2e: true`.

| Input | Meaning | Default |
|---|---|---|
| `e2e` | Run the e2e job. | `false` |
| `e2e-project` | The e2e test project path (.NET) or the Playwright directory (Node). It is required for .NET. | empty |
| `deploy-ref` | The ref of `tsqr-deploy` that gives the stack scripts. | `develop` |

The service under test runs from the checkout of the caller. The other services run from their `develop` branch. The job runs only the suite in `e2e-project`. It never runs the e2e tests of other repos.

The job always stops the stack. It uploads the artifacts `e2e-results` and `e2e-service-logs`.

.NET example:

```yaml
jobs:
  ci:
    uses: lstbob/tsqr-deploy/.github/workflows/dotnet-ci.yml@develop
    with:
      solution: TSQR.Example.sln
      e2e: true
      e2e-project: tests/TSQR.Example.E2E
```

If `e2e` is true, the unit test step skips the tests with the category `e2e`.

Node example:

```yaml
jobs:
  ci:
    uses: lstbob/tsqr-deploy/.github/workflows/node-ci.yml@develop
    with:
      e2e: true
      e2e-project: e2e
```

The Node job also starts the UI (`E2E_UI=1`) and sets `TSQR_UI_URL`.
