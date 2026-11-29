using Reqnroll;

namespace TSQR.__NAME__.E2E.Support;

[Binding]
public sealed class Hooks(ScenarioState state)
{
    [BeforeScenario]
    public void StartScenario() =>
        state.Api = new HttpClient { BaseAddress = new Uri(E2EConfig.BaseUrl + "/") };

    [AfterScenario]
    public void EndScenario()
    {
        state.Json?.Dispose();
        state.Response?.Dispose();
        state.Api?.Dispose();
    }
}
