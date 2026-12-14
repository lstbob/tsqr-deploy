# Requirements

- REQ-1 (ubiquitous): The .NET CI workflow shall have the boolean input warnings-as-errors with the default true.
- REQ-2 (ubiquitous): The .NET CI workflow shall run the vulnerable-package check with dotnet list package --vulnerable --include-transitive after the restore step and before the build step.
- REQ-3 (state): While the input warnings-as-errors is true, the .NET CI workflow shall pass -warnaserror to the build command.
- REQ-4 (unwanted): If the vulnerable-package check reports a vulnerable package, then the .NET CI workflow shall fail the build-test job.
- REQ-5 (unwanted): If the vulnerable-package check reports no vulnerable package, then the .NET CI workflow shall continue to the build step.
- REQ-6 (unwanted): If the dotnet list package command exits with a non-zero code, then the .NET CI workflow shall fail the build-test job.
