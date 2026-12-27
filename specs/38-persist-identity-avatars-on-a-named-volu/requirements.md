# Requirements

- REQ-1 (ubiquitous): The Compose stack shall mount the named volume identity-avatars at /app/avatars in the service identity.
- REQ-2 (ubiquitous): The Compose stack shall declare the volume identity-avatars at the top level of docker-compose.yml.
- REQ-3 (ubiquitous): The Compose stack shall mount no tmpfs at /app/avatars in the service identity.
- REQ-4 (event): When the service identity is re-created with docker compose up --build, the Compose stack shall keep a file that was written to /app/avatars before.
- REQ-5 (unwanted): If the service identity has no named volume at /app/avatars or mounts a tmpfs or a bind mount there, then the hardening check shall exit with a non-zero code and print FAIL.
- REQ-6 (ubiquitous): The Compose stack shall keep the service identity with a read-only root filesystem, a non-root user and a tmpfs at /tmp.
- REQ-7 (ubiquitous): The README shall state that the volume identity-avatars holds the avatars and that docker compose down -v deletes it.
