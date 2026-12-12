# Requirements

- REQ-1 (ubiquitous): The deploy stack shall define the compose secret jwt_private_key with a file source that takes its path from the variable JWT_PRIVATE_KEY_FILE.
- REQ-2 (ubiquitous): The deploy stack shall mount the secret jwt_private_key into the service autheo only.
- REQ-3 (ubiquitous): The deploy stack shall set Jwt__PrivateKeyPath of the service autheo to /run/secrets/jwt_private_key.
- REQ-4 (unwanted): If a compose file sets Jwt__PrivateKeyBase64, Jwt__PrivateKey or Jwt__Key in the environment of any service, then the deploy stack shall fail the secrets policy check with a non-zero exit code.
- REQ-5 (ubiquitous): The deploy stack shall give .env.example the variable JWT_PRIVATE_KEY_FILE and no variable JWT_PRIVATE_KEY_BASE64.
- REQ-6 (event): When an operator runs docker inspect on the autheo container, the deploy stack shall show no JWT private key material in the output.
- REQ-7 (state): While the stack runs, the deploy stack shall let the non-root user of the autheo container read the PEM private key at /run/secrets/jwt_private_key.
- REQ-8 (ubiquitous): The deploy stack shall set ASPNETCORE_ENVIRONMENT to Production for the services tool-lib, autheo, identity, support, soup-kitchen, communities and learning.
- REQ-9 (ubiquitous): The deploy stack shall set ASPNETCORE_ENVIRONMENT to Docker for the service gateway.
- REQ-10 (unwanted): If a service sets ASPNETCORE_ENVIRONMENT to Development or omits it, then the deploy stack shall fail the secrets policy check with a non-zero exit code.
- REQ-11 (event): When e2e/ci-prepare.sh creates an env file, the deploy stack shall write the private key as a PEM file with the mode 444 and set JWT_PRIVATE_KEY_FILE in the env file to the path of that file.
- REQ-12 (unwanted): If the file named by JWT_PRIVATE_KEY_FILE does not exist, then the deploy stack shall make up.sh exit with a non-zero code and print the path of the missing file before docker compose starts.
- REQ-13 (ubiquitous): The deploy stack shall ignore the folder secrets/ in git.
- REQ-14 (ubiquitous): The deploy stack shall document the file secret, the file mode rule, the environment policy and the secrets that remain environment variables in SECURITY.md and README.md.
