# Requirements

- REQ-1 (ubiquitous): The compose stack shall mount the named volume "supportattachments" in the service support at "/var/lib/tsqr-support/attachments" with read-write access.
- REQ-2 (ubiquitous): The compose stack shall declare the volume "supportattachments" at the top level of docker-compose.yml.
- REQ-3 (ubiquitous): The compose stack shall keep the service support with a read-only root filesystem and a non-root user.
- REQ-4 (ubiquitous): The README shall state that the backup job does not include the volume "supportattachments".
- REQ-5 (ubiquitous): The README shall state that "docker compose down -v" deletes the volume "supportattachments".
