using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using Reqnroll;
using TSQR.__NAME__.E2E.Support;

namespace TSQR.__NAME__.E2E.Steps;

[Binding]
public sealed class ApiSteps(ScenarioState state)
{
    private static readonly SemaphoreSlim AdminSignIn = new(1, 1);
    private static string? adminToken;

    [Given("I am signed in as the admin")]
    public async Task GivenIAmSignedInAsTheAdmin()
    {
        await AdminSignIn.WaitAsync();
        try
        {
            if (adminToken is null)
            {
                var body = JsonSerializer.Serialize(new { email = E2EConfig.AdminEmail, password = E2EConfig.AdminPassword });
                await Send(HttpMethod.Post, "/api/auth/login", body, authorize: false);
                Assert.True(Response.IsSuccessStatusCode, $"Admin sign-in failed with status {(int)Response.StatusCode}.");

                using var json = JsonDocument.Parse(state.Body!);
                adminToken = json.RootElement.GetProperty("accessToken").GetString();
            }
        }
        finally
        {
            AdminSignIn.Release();
        }

        state.AccessToken = adminToken;
    }

    [Given("I am not signed in")]
    public void GivenIAmNotSignedIn() => state.AccessToken = null;

    [When("I send a GET request to {string}")]
    public Task WhenIGet(string path) => Send(HttpMethod.Get, path, null);

    [When("I send a POST request to {string} with body:")]
    public Task WhenIPost(string path, string body) => Send(HttpMethod.Post, path, body);

    [When("I send a PATCH request to {string} with body:")]
    public Task WhenIPatch(string path, string body) => Send(HttpMethod.Patch, path, body);

    [When("I send a DELETE request to {string}")]
    public Task WhenIDelete(string path) => Send(HttpMethod.Delete, path, null);

    [Then("the response status is {int}")]
    public void ThenTheResponseStatusIs(int status) => Assert.Equal(status, (int)Response.StatusCode);

    [Then("the response status is not a server error")]
    public void ThenTheResponseStatusIsNotAServerError() =>
        Assert.True((int)Response.StatusCode < 500, $"Status was {(int)Response.StatusCode}.");

    [Then("the response JSON has {string}")]
    public void ThenTheResponseJsonHas(string jsonPath) =>
        Assert.True(TryResolve(jsonPath, out _), $"The response JSON has no value at \"{jsonPath}\".");

    [Then("the response JSON {string} is {string}")]
    public void ThenTheResponseJsonIs(string jsonPath, string value)
    {
        Assert.True(TryResolve(jsonPath, out var element), $"The response JSON has no value at \"{jsonPath}\".");
        var actual = element.ValueKind == JsonValueKind.String ? element.GetString() : element.GetRawText();
        Assert.Equal(value, actual);
    }

    [Then("the response header {string} is {string}")]
    public void ThenTheResponseHeaderIs(string name, string value)
    {
        Assert.True(TryGetHeader(name, out var actual), $"The response has no header \"{name}\".");
        Assert.Equal(value, actual);
    }

    [Then("the response header {string} exists")]
    public void ThenTheResponseHeaderExists(string name) =>
        Assert.True(TryGetHeader(name, out _), $"The response has no header \"{name}\".");

    private HttpResponseMessage Response => state.Response ?? throw new InvalidOperationException("No request was sent.");

    private async Task Send(HttpMethod method, string path, string? body, bool authorize = true)
    {
        using var request = new HttpRequestMessage(method, path.TrimStart('/'));
        if (authorize && state.AccessToken is not null)
        {
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", state.AccessToken);
        }

        if (body is not null)
        {
            request.Content = new StringContent(body, Encoding.UTF8, "application/json");
        }

        state.Response?.Dispose();
        state.Response = await state.Api.SendAsync(request);
        state.Body = await state.Response.Content.ReadAsStringAsync();
        state.Json?.Dispose();
        state.Json = null;
    }

    private bool TryGetHeader(string name, out string? value)
    {
        value = null;
        if (Response.Headers.TryGetValues(name, out var values) || Response.Content.Headers.TryGetValues(name, out values))
        {
            value = string.Join(",", values);
            return true;
        }

        return false;
    }

    private bool TryResolve(string jsonPath, out JsonElement element)
    {
        state.Json ??= JsonDocument.Parse(state.Body ?? string.Empty);
        element = state.Json.RootElement;
        foreach (var segment in jsonPath.Split('.'))
        {
            if (element.ValueKind == JsonValueKind.Object && element.TryGetProperty(segment, out var child))
            {
                element = child;
            }
            else if (element.ValueKind == JsonValueKind.Array
                     && int.TryParse(segment, out var index)
                     && index >= 0
                     && index < element.GetArrayLength())
            {
                element = element[index];
            }
            else
            {
                return false;
            }
        }

        return true;
    }
}
