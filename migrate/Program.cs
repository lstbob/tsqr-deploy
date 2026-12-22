using System.Text.RegularExpressions;
using DbUp;
using DbUp.ScriptProviders;
using Npgsql;

namespace TSQR.Migrate;

internal static partial class Program
{
    [GeneratedRegex(@"^[0-9]{4}_[A-Za-z0-9_-]+\.sql$")]
    private static partial Regex ScriptName();

    private static int Main()
    {
        var root = Environment.GetEnvironmentVariable("MIGRATIONS_DIR") is { Length: > 0 } dir ? dir : "/migrations";
        var password = Environment.GetEnvironmentVariable("TSQR_OWNER_PASSWORD");
        if (string.IsNullOrEmpty(password))
        {
            Console.Error.WriteLine("migrate: TSQR_OWNER_PASSWORD is not set");
            return 1;
        }

        var timeout = int.TryParse(Environment.GetEnvironmentVariable("MIGRATE_CONNECT_TIMEOUT_SECONDS"), out var t) && t > 0 ? t : 120;
        var scriptTimeout = int.TryParse(Environment.GetEnvironmentVariable("MIGRATE_SCRIPT_TIMEOUT_SECONDS"), out var s) && s > 0 ? s : 600;
        var builder = new NpgsqlConnectionStringBuilder
        {
            Host = Environment.GetEnvironmentVariable("MIGRATE_HOST") is { Length: > 0 } h ? h : "postgres",
            Port = int.TryParse(Environment.GetEnvironmentVariable("MIGRATE_PORT"), out var p) ? p : 5432,
            Username = "tsqr_owner",
            Password = password,
            Timeout = 5,
        };

        if (!Directory.Exists(root))
        {
            Console.Error.WriteLine($"migrate: migrations directory {root} does not exist");
            return 1;
        }

        var databases = Directory.GetDirectories(root)
            .Select(Path.GetFileName)
            .OfType<string>()
            .OrderBy(n => n, StringComparer.Ordinal)
            .ToList();

        foreach (var database in databases)
        {
            foreach (var file in Directory.GetFiles(Path.Combine(root, database), "*.sql").Select(Path.GetFileName).OfType<string>())
            {
                if (!ScriptName().IsMatch(file))
                {
                    Console.Error.WriteLine($"migrate: {database}: {file}: the name does not match NNNN_name.sql");
                    return 1;
                }
            }
        }

        var connections = new Dictionary<string, string>();
        foreach (var database in databases)
        {
            builder.Database = database;
            var connectionString = builder.ConnectionString;
            var error = Validate(database, connectionString, timeout);
            if (error is not null)
            {
                Console.Error.WriteLine($"migrate: {database}: {error}");
                return 1;
            }
            connections[database] = connectionString;
        }

        foreach (var database in databases)
        {
            var folder = Path.Combine(root, database);
            var baseline = ReadBaseline(Path.Combine(folder, "baseline.txt"));
            var upgrader = DeployChanges.To
                .PostgresqlDatabase(connections[database])
                .WithScriptsFromFileSystem(folder, new FileSystemScriptOptions
                {
                    IncludeSubDirectories = false,
                    UseOnlyFilenameForScriptName = true,
                    Filter = path => ScriptName().IsMatch(Path.GetFileName(path)) && !baseline.Contains(Path.GetFileName(path)),
                })
                .JournalToPostgresqlTable("public", "_SchemaVersions")
                .WithTransactionPerScript()
                .WithExecutionTimeout(TimeSpan.FromSeconds(scriptTimeout))
                .LogToNowhere()
                .Build();

            var result = upgrader.PerformUpgrade();
            foreach (var script in result.Scripts)
            {
                Console.WriteLine($"migrate: {database}: applied {script.Name}");
            }

            if (!result.Successful)
            {
                var failed = result.ErrorScript?.Name ?? "unknown";
                Console.Error.WriteLine($"migrate: {database}: {failed}: {result.Error?.Message}");
                return 1;
            }

            Console.WriteLine($"migrate: {database}: applied {result.Scripts.Count()} scripts");
        }

        return 0;
    }

    private static HashSet<string> ReadBaseline(string path)
    {
        if (!File.Exists(path))
        {
            return [];
        }

        return File.ReadAllLines(path)
            .Select(l => l.Trim())
            .Where(l => l.Length > 0)
            .ToHashSet(StringComparer.Ordinal);
    }

    private static string? Validate(string database, string connectionString, int timeoutSeconds)
    {
        var deadline = DateTime.UtcNow.AddSeconds(timeoutSeconds);
        while (true)
        {
            try
            {
                using var connection = new NpgsqlConnection(connectionString);
                connection.Open();
                using var command = new NpgsqlCommand("select to_regclass('public.\"_SchemaVersions\"') is not null", connection);
                return (bool)command.ExecuteScalar()!
                    ? null
                    : "the table \"_SchemaVersions\" does not exist; run infra/99-schema-baseline.sh first";
            }
            catch (PostgresException ex) when (ex.SqlState == "3D000")
            {
                return $"the database does not exist ({database})";
            }
            catch (PostgresException ex) when (ex.SqlState is not ("57P03" or "53300"))
            {
                return ex.Message;
            }
            catch (Exception ex) when (ex is NpgsqlException or System.Net.Sockets.SocketException or TimeoutException or IOException)
            {
                if (DateTime.UtcNow >= deadline)
                {
                    return $"PostgreSQL did not accept a connection within {timeoutSeconds} seconds: {ex.Message}";
                }

                Thread.Sleep(2000);
            }
        }
    }
}
