# Requirements

- REQ-1 (ubiquitous): The compose stack shall publish the ports of the gateway, ui and support-ui services on 127.0.0.1 only.
- REQ-2 (ubiquitous): The compose stack shall declare the networks edge, backend, data and admin.
- REQ-3 (ubiquitous): The compose stack shall declare the network data with internal set to true.
- REQ-4 (ubiquitous): The compose stack shall attach the ui service to the network edge only.
- REQ-5 (ubiquitous): The compose stack shall attach the postgres service to the networks data and admin and to no other network.
- REQ-6 (ubiquitous): The compose stack shall attach the gateway service to the networks edge and backend and not to the network data.
- REQ-7 (ubiquitous): The compose stack shall attach each of the services tool-lib, autheo, identity, support, soup-kitchen, communities and learning to the networks backend and data and to no other network.
- REQ-8 (ubiquitous): The compose stack shall attach the support-ui service to the networks edge and backend and not to the network data.
- REQ-9 (ubiquitous): The compose stack shall attach the rabbitmq service to the networks data and admin and to no other network.
- REQ-10 (state): While the compose stack runs, the ui container shall refuse a TCP connection to postgres:5432.
- REQ-11 (state): While the compose stack runs, the gateway container shall refuse a TCP connection to postgres:5432.
- REQ-12 (state): While the compose stack runs, the gateway shall return HTTP status 200 for the route /api/auth/health.
- REQ-13 (ubiquitous): The README and SECURITY documents shall describe the four networks and the loopback binding of the published ports.
- REQ-14 (ubiquitous): The compose stack shall declare no network named tsqr-net.
