# Requirements

- REQ-1 (ubiquitous): The service image shall run its main process with a user id that is not 0 when it starts with docker run and no --user option.
- REQ-2 (event): When a service image starts alone without root, the service image shall answer its health check, or GET / for the two UI images, with HTTP 200.
- REQ-3 (event): When the identity image starts without root and without a tmpfs, the identity image shall allow a write to /app/avatars.
- REQ-4 (event): When the compose stack of tsqr-deploy starts, the deploy stack shall pass the checks non-root-containers.sh and compose-hardening.sh.
- REQ-5 (unwanted): If a service Dockerfile has no USER instruction in its last stage, or its last USER instruction sets root or 0, then the Dockerfile check shall exit with a non-zero code and print FAIL.
