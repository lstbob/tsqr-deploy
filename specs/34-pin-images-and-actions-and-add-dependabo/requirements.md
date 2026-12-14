# Requirements

- REQ-1 (ubiquitous): The tsqr-deploy repository shall pin every image in docker-compose.yml and e2e/compose.e2e.yml by a sha256 digest.
- REQ-2 (ubiquitous): The tsqr-deploy repository shall pin every third-party action in .github/workflows to a 40-character commit SHA.
- REQ-3 (ubiquitous): The tsqr-deploy repository shall provide .github/dependabot.yml with the ecosystems github-actions, docker-compose and nuget, each with the target branch develop and a schedule.
- REQ-4 (event): When a pull request starts the reusable workflows dotnet-ci.yml or node-ci.yml, the tsqr-deploy repository shall give each job the permission packages: read and no job the permission packages: write.
- REQ-5 (state): While a run is a push to the default branch with push-image set and a Dockerfile given, the tsqr-deploy repository shall push the image in the job publish-image, which is the only job with the permission packages: write.
- REQ-6 (event): When the job build-test of dotnet-ci.yml or node-ci.yml builds an image, the tsqr-deploy repository shall scan it with Trivy and fail the job on a finding of severity HIGH or CRITICAL.
- REQ-7 (ubiquitous): The tsqr-deploy repository shall run a CodeQL job in dotnet-ci.yml (language csharp) and in node-ci.yml (language javascript-typescript).
- REQ-8 (unwanted): If an image, an action, a permission, a scan step or a Dependabot entry breaks REQ-1 to REQ-7, then the tsqr-deploy repository shall make the check e2e/checks/supply-chain.sh print FAIL and exit with a non-zero code.
- REQ-9 (ubiquitous): The tsqr-deploy repository shall provide the Dependabot templates templates/dependabot/dotnet.yml (github-actions, docker, nuget) and templates/dependabot/node.yml (github-actions, docker, npm), each with the target branch develop.
