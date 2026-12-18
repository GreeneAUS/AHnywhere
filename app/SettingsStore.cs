using System.Text.Json;
using Microsoft.Win32;

namespace AHnywhere;

internal sealed class AppSettings
{
    public string WowAddonDir { get; set; } = "";
    public string ClientId { get; set; } = "";
    public string ClientSecret { get; set; } = "";
    public string UndermineApiKey { get; set; } = "";
    public string Market { get; set; } = "";
    public int? RemindSeconds { get; set; }
    public bool StartWithWindows { get; set; }
}

internal static class SettingsStore
{
    private const string RunName = "AHnywhere";
    private const string OldRunName = "AHP";
    private static readonly JsonSerializerOptions JsonOpts = new() { WriteIndented = true };
    private static string? _appDir;

    public static string AppDir => _appDir ??= ResolveAppDir();

    public static string SettingsPath => Path.Combine(AppDir, "settings.json");
    public static string DataDir => Path.Combine(AppDir, "data");

    public static AppSettings Load()
    {
        RetargetStartup();
        Directory.CreateDirectory(AppDir);
        AppSettings settings;
        if (File.Exists(SettingsPath))
        {
            settings = JsonSerializer.Deserialize<AppSettings>(File.ReadAllText(SettingsPath)) ?? new AppSettings();
        }
        else
        {
            settings = ImportNearby() ?? new AppSettings();
        }

        settings.StartWithWindows = IsStartupRegistered();
        return settings;
    }

    public static void Save(AppSettings settings)
    {
        Directory.CreateDirectory(AppDir);
        var copy = new AppSettings
        {
            WowAddonDir = settings.WowAddonDir?.Trim() ?? "",
            ClientId = settings.ClientId?.Trim() ?? "",
            ClientSecret = settings.ClientSecret?.Trim() ?? "",
            UndermineApiKey = settings.UndermineApiKey?.Trim() ?? "",
            Market = ForeverMarkets.Find(settings.Market)?.Id ?? "",
            RemindSeconds = NormalizeRemind(settings.RemindSeconds),
            StartWithWindows = settings.StartWithWindows
        };
        File.WriteAllText(SettingsPath, JsonSerializer.Serialize(copy, JsonOpts));
        ApplyStartup(copy.StartWithWindows);
    }

    public static readonly (string Label, int Seconds)[] RemindChoices =
    [
        ("Off", 0),
        ("Once", -1),
        ("Every 1 minute", 60),
        ("Every 2 minutes", 120),
        ("Every 5 minutes", 300),
        ("Every 10 minutes", 600),
        ("Every 30 minutes", 1800),
    ];

    public static int NormalizeRemind(int? seconds)
    {
        if (seconds is int value)
        {
            foreach (var choice in RemindChoices)
            {
                if (choice.Seconds == value)
                    return value;
            }
        }
        return -1;
    }

    public static string? ValidateAddonDir(string? path)
    {
        if (string.IsNullOrWhiteSpace(path))
            return "Choose the Interface\\AddOns folder.";
        string full;
        try { full = Path.GetFullPath(path.Trim()); }
        catch { return "That folder path is not valid."; }
        if (full.Contains("\\WTF\\", StringComparison.OrdinalIgnoreCase)
            || full.EndsWith("\\WTF", StringComparison.OrdinalIgnoreCase)
            || full.Contains("\\SavedVariables\\", StringComparison.OrdinalIgnoreCase)
            || full.EndsWith("\\SavedVariables", StringComparison.OrdinalIgnoreCase))
            return "Pick Interface\\AddOns, not WTF or SavedVariables.";
        if (!Directory.Exists(full))
            return "That AddOns folder does not exist.";
        return null;
    }

    private static AppSettings? ImportNearby()
    {
        foreach (var dir in NearbyDirs())
        {
            var configPath = Path.Combine(dir, "config.json");
            var secretsPath = Path.Combine(dir, "secrets.json");
            if (!File.Exists(configPath) && !File.Exists(secretsPath))
                continue;
            var settings = new AppSettings();
            if (File.Exists(configPath))
            {
                using var doc = JsonDocument.Parse(File.ReadAllText(configPath));
                if (doc.RootElement.TryGetProperty("wowAddonDir", out var addon))
                    settings.WowAddonDir = addon.GetString() ?? "";
            }
            if (File.Exists(secretsPath))
            {
                using var doc = JsonDocument.Parse(File.ReadAllText(secretsPath));
                settings.ClientId = ReadString(doc.RootElement, "clientId");
                settings.ClientSecret = ReadString(doc.RootElement, "clientSecret");
                settings.UndermineApiKey = ReadString(doc.RootElement, "undermineApiKey");
            }
            return settings;
        }
        return null;
    }

    private static IEnumerable<string> NearbyDirs()
    {
        var dir = AppContext.BaseDirectory;
        yield return dir;
        var parent = Path.GetFullPath(Path.Combine(dir, ".."));
        yield return parent;
        yield return Path.GetFullPath(Path.Combine(parent, ".."));
    }

    private static string ReadString(JsonElement el, string name) =>
        el.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.String
            ? value.GetString() ?? ""
            : "";

    private static void ApplyStartup(bool enabled)
    {
        using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run", true)
            ?? throw new InvalidOperationException("Could not open the startup registry key.");
        if (enabled)
            key.SetValue(RunName, "\"" + Application.ExecutablePath + "\" --tray");
        else if (key.GetValue(RunName) != null)
            key.DeleteValue(RunName, false);
        RemoveOldStartup(key);
    }

    private static string ResolveAppDir()
    {
        var root = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        var dir = Path.Combine(root, "AHnywhere");
        var old = Path.Combine(root, "AHP");
        if (!File.Exists(Path.Combine(dir, "settings.json")) && Directory.Exists(old))
        {
            try
            {
                if (!Directory.Exists(dir))
                    Directory.Move(old, dir);
                else
                    CopyTree(old, dir);
            }
            catch (Exception)
            {
                try { CopyTree(old, dir); } catch (Exception) { }
            }
        }
        return dir;
    }

    private static void CopyTree(string source, string dest)
    {
        Directory.CreateDirectory(dest);
        foreach (var file in Directory.GetFiles(source))
        {
            var target = Path.Combine(dest, Path.GetFileName(file));
            if (!File.Exists(target))
                File.Copy(file, target);
        }
        foreach (var sub in Directory.GetDirectories(source))
            CopyTree(sub, Path.Combine(dest, Path.GetFileName(sub)));
    }

    private static void RetargetStartup()
    {
        using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run", true);
        if (key == null)
            return;

        var current = key.GetValue(RunName) as string;
        var legacy = key.GetValue(OldRunName) as string;
        var currentOurs = !string.IsNullOrWhiteSpace(current) && IsOurStartup(current);
        var legacyOurs = !string.IsNullOrWhiteSpace(legacy) && IsOurStartup(legacy);
        if (!currentOurs && !legacyOurs)
            return;

        var target = "\"" + Application.ExecutablePath + "\" --tray";
        if (currentOurs)
        {
            if (!PointsAtThisExe(current!))
                key.SetValue(RunName, target);
        }
        else if (legacyOurs && string.IsNullOrWhiteSpace(current))
        {
            key.SetValue(RunName, target);
        }

        if (legacyOurs && (currentOurs || string.IsNullOrWhiteSpace(current)))
            key.DeleteValue(OldRunName, false);
    }

    private static bool PointsAtThisExe(string command) =>
        command.Contains(Application.ExecutablePath, StringComparison.OrdinalIgnoreCase);

    private static void RemoveOldStartup(RegistryKey key)
    {
        if (key.GetValue(OldRunName) is string old && IsOurStartup(old))
            key.DeleteValue(OldRunName, false);
    }

    private static bool IsOurStartup(string command) =>
        command.Contains("AHP.exe", StringComparison.OrdinalIgnoreCase)
        || command.Contains("AHnywhere.exe", StringComparison.OrdinalIgnoreCase);

    private static bool IsStartupRegistered()
    {
        using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run", false);
        var value = key?.GetValue(RunName) as string;
        return !string.IsNullOrWhiteSpace(value)
            && value.Contains(Application.ExecutablePath, StringComparison.OrdinalIgnoreCase);
    }
}
