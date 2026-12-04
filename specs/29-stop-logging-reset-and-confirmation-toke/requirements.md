# Requirements

- REQ-1 (ubiquitous): The Docker Compose stack shall not set the environment key Email__LogResetToken for any service.
- REQ-2 (ubiquitous): The Docker Compose stack shall not set the environment key Email__LogConfirmationToken for any service.
- REQ-3 (ubiquitous): The Docker Compose stack shall keep the keys Email__PasswordResetUrl for the autheo service and Email__ConfirmationUrl for the identity service.
- REQ-4 (unwanted): If a compose file of the Docker Compose stack sets Email__LogResetToken or Email__LogConfirmationToken, then the stack check no-token-logging-flags.sh shall exit with a non-zero code.
