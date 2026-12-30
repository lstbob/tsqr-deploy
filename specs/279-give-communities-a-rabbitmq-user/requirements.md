# Requirements

- REQ-1 (ubiquitous): The deploy stack shall define the RabbitMQ service user tsqr-communities in rabbitmq/users.conf with the password variable RABBITMQ_COMMUNITIES_PASSWORD and no consumed routing keys.
- REQ-2 (ubiquitous): The deploy stack shall give the user tsqr-communities a topic write pattern on the exchange tsqr.integration-events that allows only the routing keys MemberJoinedCommunity and MemberLeftCommunity.
- REQ-3 (event): When tsqr-communities publishes MemberJoinedCommunity or MemberLeftCommunity to the exchange tsqr.integration-events, the deploy stack shall confirm the message.
- REQ-4 (unwanted): If tsqr-communities publishes to the exchange tsqr.integration-events with a routing key other than MemberJoinedCommunity and MemberLeftCommunity, then the deploy stack shall refuse the message with ACCESS_REFUSED.
- REQ-5 (unwanted): If tsqr-autheo, tsqr-identity or tsqr-tool-lib publishes MemberJoinedCommunity or MemberLeftCommunity to the exchange tsqr.integration-events, then the deploy stack shall refuse the message with ACCESS_REFUSED.
- REQ-6 (ubiquitous): The deploy stack shall declare no queue, no dead-letter exchange and no dead-letter queue for tsqr-communities.
- REQ-7 (unwanted): If tsqr-communities declares or deletes an exchange, or reads from the queue of another service, then the deploy stack shall refuse the request with ACCESS_REFUSED.
- REQ-8 (ubiquitous): The deploy stack shall give the user tsqr-communities no user tags.
- REQ-9 (ubiquitous): The deploy stack shall configure communities in docker-compose.yml with RabbitMq__Host rabbitmq, RabbitMq__User tsqr-communities, RabbitMq__Password from RABBITMQ_COMMUNITIES_PASSWORD and RabbitMq__DeclareTopology false.
- REQ-10 (state): While the service rabbitmq is not healthy, the deploy stack shall not start the service communities.
- REQ-11 (unwanted): If RABBITMQ_COMMUNITIES_PASSWORD is empty or not set, then the deploy stack shall stop docker compose with an error that names the variable.
- REQ-12 (ubiquitous): The deploy stack shall keep only a value that starts with CHANGE_ME_ for RABBITMQ_COMMUNITIES_PASSWORD in .env.example.
- REQ-13 (event): When e2e/ci-prepare.sh creates an env file, the deploy stack shall write a new random value for RABBITMQ_COMMUNITIES_PASSWORD.
- REQ-14 (ubiquitous): The deploy stack shall document the user tsqr-communities, its publish permission, the variable RABBITMQ_COMMUNITIES_PASSWORD and the upgrade step in README.md and SECURITY.md.
- REQ-15 (state): While the service communities runs an image that does not use RabbitMQ, the deploy stack shall start and report all services healthy.
