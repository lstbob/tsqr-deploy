namespace TSQR.__NAME__.E2E.Support;

public static class E2EConfig
{
    public static string BaseUrl => Required("TSQR_BASE_URL");

    public static string AdminEmail => Optional("TSQR_ADMIN_EMAIL", "admin@townssquare.local");

    public static string AdminPassword => Optional("TSQR_ADMIN_PASSWORD", "ChangeMe!123");

    private static string Required(string name)
    {
        var value = Environment.GetEnvironmentVariable(name);
        if (string.IsNullOrWhiteSpace(value))
        {
            throw new InvalidOperationException($"The environment variable {name} is not set.");
        }

        return value.TrimEnd('/');
    }

    private static string Optional(string name, string fallback)
    {
        var value = Environment.GetEnvironmentVariable(name);
        return string.IsNullOrWhiteSpace(value) ? fallback : value;
    }
}
