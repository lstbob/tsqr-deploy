# Requirements

- REQ-1 (ubiquitous): The deploy stack shall run every service container with a user id that is not 0.
- REQ-2 (ubiquitous): The deploy stack shall mount the root filesystem of every service container read-only.
- REQ-3 (ubiquitous): The deploy stack shall drop all Linux capabilities from every service container.
- REQ-4 (ubiquitous): The deploy stack shall set no-new-privileges on every service container.
- REQ-5 (ubiquitous): The deploy stack shall set a memory limit on every service container.
- REQ-6 (ubiquitous): The deploy stack shall set the restart policy unless-stopped on every service container.
- REQ-7 (ubiquitous): The deploy stack shall give every service container a writable tmpfs at /tmp.
- REQ-8 (ubiquitous): The deploy stack shall probe the health of the .NET services tool-lib, autheo, identity, support, soup-kitchen, communities and learning without curl or wget.
- REQ-9 (event): When the stack has started, the deploy stack shall report every service that has a health check as healthy.
- REQ-10 (unwanted): If a compose file removes or weakens a hardening setting of a service, then the deploy stack shall fail its hardening check with a non-zero exit code.
- REQ-11 (ubiquitous): The deploy stack shall give the identity service a writable folder at /app/avatars.
