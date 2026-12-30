# Requirements

- REQ-1 (ubiquitous): The deploy stack shall list UserNameChanged and UserRegistered as the consumed routing keys of tsqr-tool-lib in rabbitmq/users.conf.
- REQ-2 (event): When the service rabbitmq starts, the deploy stack shall declare the queue tsqr-tool-lib.integration-events, the dead-letter exchange tsqr-tool-lib.integration-events.dlx and the dead-letter queue tsqr-tool-lib.integration-events.dlq.
- REQ-3 (event): When the service rabbitmq starts, the deploy stack shall bind the queue tsqr-tool-lib.integration-events to tsqr.integration-events with the routing keys UserNameChanged and UserRegistered only.
- REQ-4 (event): When tsqr-tool-lib reads from tsqr-tool-lib.integration-events or tsqr-tool-lib.integration-events.dlq, the deploy stack shall accept the read.
- REQ-5 (unwanted): If tsqr-autheo or tsqr-identity reads from the queue or the dead-letter queue of tsqr-tool-lib, then the deploy stack shall refuse the read with ACCESS_REFUSED.
- REQ-6 (unwanted): If tsqr-tool-lib publishes the routing key UserRegistered or UserNameChanged to tsqr.integration-events, then the deploy stack shall refuse the message with ACCESS_REFUSED.
- REQ-7 (event): When the stack starts with the current Tool Library image, the deploy stack shall keep tool-lib connected to the broker as tsqr-tool-lib without ACCESS_REFUSED in its log.
- REQ-8 (ubiquitous): The deploy stack shall describe in README.md that tsqr-tool-lib receives UserNameChanged and UserRegistered.
