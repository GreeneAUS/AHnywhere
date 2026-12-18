using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace AHnywhere;

internal sealed class PriceRec
{
    public int Listings;
    public long Quantity;
    public long BuyoutQty;
    public long BuyoutTotal;
    public double? MinUnit;
    public Dictionary<long, long> Ladder { get; } = new();
}

internal readonly record struct RowNumbers(long? Min, long? Avg, long? Med, long Qty, int N, long[] Ladder);

internal static class PriceMath
{
    public static void AddStack(Dictionary<long, PriceRec> map, long itemId, long count, long? stackCopper)
    {
        if (itemId <= 0 || count <= 0)
            return;
        if (!map.TryGetValue(itemId, out var rec))
        {
            rec = new PriceRec();
            map[itemId] = rec;
        }
        rec.Listings++;
        rec.Quantity += count;
        if (stackCopper is not long stack || stack <= 0)
            return;
        var unit = (double)stack / count;
        var rounded = (long)Math.Floor(unit + 0.5);
        if (rounded <= 0)
            return;
        if (rec.MinUnit is not double min || unit < min)
            rec.MinUnit = unit;
        rec.BuyoutQty += count;
        rec.BuyoutTotal += stack;
        rec.Ladder.TryGetValue(rounded, out var prev);
        rec.Ladder[rounded] = prev + count;
    }

    public static long? Median(IReadOnlyDictionary<long, long> ladder, long buyoutQty)
    {
        if (buyoutQty <= 0 || ladder.Count == 0)
            return null;
        long acc = 0;
        var half = buyoutQty / 2.0;
        long last = 0;
        foreach (var price in ladder.Keys.OrderBy(p => p))
        {
            last = price;
            acc += ladder[price];
            if (acc >= half)
                return price;
        }
        return last;
    }

    public static long[] Ladder(IReadOnlyDictionary<long, long> ladder)
    {
        if (ladder.Count == 0)
            return Array.Empty<long>();
        var prices = ladder.Keys.OrderBy(p => p).ToArray();
        var n = prices.Length;
        var limit = n >= 40 ? 39 : n;
        var flat = new List<long>(Math.Min(n, 40) * 2);
        for (var i = 0; i < limit; i++)
        {
            flat.Add(prices[i]);
            flat.Add(ladder[prices[i]]);
        }
        if (n >= 40)
        {
            long qty = 0;
            long value = 0;
            for (var i = 39; i < n; i++)
            {
                var q = ladder[prices[i]];
                qty += q;
                value += q * prices[i];
            }
            if (qty > 0)
            {
                flat.Add((long)Math.Floor(value / (double)qty + 0.5));
                flat.Add(qty);
            }
        }
        return flat.ToArray();
    }

    public static RowNumbers Numbers(PriceRec rec)
    {
        long? min = null;
        if (rec.MinUnit is double unit)
        {
            min = (long)Math.Floor(unit + 0.5);
            if (min <= 0)
                min = null;
        }
        long? avg = null;
        long? med = null;
        if (rec.BuyoutQty > 0 && min is long)
        {
            avg = (long)Math.Floor(rec.BuyoutTotal / (double)rec.BuyoutQty + 0.5);
            med = Median(rec.Ladder, rec.BuyoutQty);
            if (med is null or <= 0)
                med = min;
            if (avg is null or <= 0)
                avg = min;
        }
        return new RowNumbers(min, avg, med, rec.Quantity, rec.Listings, Ladder(rec.Ladder));
    }

    public static bool SelfTest()
    {
        var linen = new Dictionary<long, PriceRec>();
        AddStack(linen, 2589, 200, 45 * 200);
        var row = Numbers(linen[2589]);
        Expect("linen min", row.Min, 45);
        Expect("linen qty", row.Qty, 200);
        Expect("linen n", row.N, 1);
        Expect("linen med", row.Med, 45);
        Expect("linen avg", row.Avg, 45);
        Expect("linen ladder", string.Join(",", row.Ladder), "45,200");

        var gear = new Dictionary<long, PriceRec>();
        AddStack(gear, 1, 1, 100);
        AddStack(gear, 1, 2, 300);
        var g = Numbers(gear[1]);
        Expect("gear min", g.Min, 100);
        Expect("gear med", g.Med, 150);
        Expect("gear avg", g.Avg, 133);
        Expect("gear ladder", string.Join(",", g.Ladder), "100,1,150,2");

        var wide = new Dictionary<long, long>();
        for (long i = 1; i <= 41; i++)
            wide[i] = 1;
        var flat = Ladder(wide);
        Expect("fold count", flat.Length, 80);
        Expect("fold last price", flat[78], 41);
        Expect("fold last qty", flat[79], 2);

        var last = new DateTime(2026, 12, 11, 3, 0, 0, DateTimeKind.Utc);
        var now = new DateTime(2026, 12, 11, 3, 10, 0, DateTimeKind.Utc);
        var mixed = new Dictionary<long, PriceRec>();
        AddStack(mixed, 7, 10, 45 * 10);
        AddStack(mixed, 7, 2, 100);
        var m = Numbers(mixed[7]);
        Expect("mixed min", m.Min, 45);
        Expect("mixed qty", m.Qty, 12);
        Expect("mixed med", m.Med, 45);
        Expect("mixed avg", m.Avg, 46);

        var bids = new Dictionary<long, PriceRec>();
        AddStack(bids, 9, 4, null);
        var b = Numbers(bids[9]);
        Expect("bid min", b.Min, null);
        Expect("bid qty", b.Qty, 4);
        Expect("bid n", b.N, 1);
        Expect("bid ladder", b.Ladder.Length, 0);

        Expect("next hour", SnapshotUpdater.NextPollUtc(last, now, 5).ToString("HH:mm", CultureInfo.InvariantCulture), "04:00");
        var last2 = new DateTime(2026, 12, 11, 3, 17, 0, DateTimeKind.Utc);
        var now2 = new DateTime(2026, 12, 11, 4, 18, 0, DateTimeKind.Utc);
        Expect("inside window", SnapshotUpdater.NextPollUtc(last2, now2, 5).ToString("HH:mm", CultureInfo.InvariantCulture), "04:17");
        var now3 = new DateTime(2026, 12, 11, 5, 30, 0, DateTimeKind.Utc);
        Expect("skip missed", SnapshotUpdater.NextPollUtc(last, now3, 5).ToString("HH:mm", CultureInfo.InvariantCulture), "06:00");
        Expect("blank market", ForeverMarkets.Find(null), null);
        Expect("empty market", ForeverMarkets.Find("  "), null);
        Expect("eu pve alliance house", ForeverMarkets.Find("eu-pve-alliance")!.HouseId, 111);
        Expect("us rp pvp horde house", ForeverMarkets.Find("us-rppvp-horde")!.HouseId, 124);
        Expect("unknown market", ForeverMarkets.Find("us-pvp-neutral"), null);

        var root = Path.Combine(Path.GetTempPath(), "ahnywhere-selftest-" + Guid.NewGuid().ToString("n"));
        var addons = Path.Combine(root, "Interface", "AddOns");
        var saved = Path.Combine(root, "WTF", "Account", "Test", "SavedVariables");
        var bare = Path.Combine(root, "bare", "Interface", "AddOns");
        Directory.CreateDirectory(bare);
        Directory.CreateDirectory(Path.Combine(addons, "AHP"));
        Directory.CreateDirectory(Path.Combine(addons, "AHP_Data"));
        Directory.CreateDirectory(saved);
        File.WriteAllText(Path.Combine(addons, "AHP", "AHP.toc"), "## Title: AHP\r\nAHP.lua\r\n");
        File.WriteAllText(Path.Combine(addons, "AHP_Data", "AHP_Data.toc"), "## Title: AHP Data\r\nPrices.lua\r\n");
        File.WriteAllText(Path.Combine(saved, "AHP.lua"), "AHP_DB = {\r\n}\r\n");
        try
        {
            var bareWarning = SnapshotUpdater.InstallAddon(bare, null, ignoreSavedPrices: true);
            Expect("bare install", bareWarning, "");
            Expect("no stub without a house", File.Exists(Path.Combine(bare, "AHnywhere_Data", "Prices.lua")), false);
            var warning = SnapshotUpdater.InstallAddon(addons, "eu-pve-alliance", ignoreSavedPrices: true);
            Expect("legacy warning", warning, "");
            var lua = File.ReadAllText(Path.Combine(addons, "AHnywhere", "AHnywhere.lua"));
            Expect("slash", lua.Contains("SLASH_AHnywhere1 = \"/ah\""), true);
            Expect("slash name", lua.Contains("SLASH_AHnywhere2 = \"/ahnywhere\""), true);
            Expect("old slash gone", lua.Contains("\"/ahp\""), false);
            Expect("changelog", File.Exists(Path.Combine(addons, "AHnywhere", "CHANGELOG.md")), true);
            Expect("server clock", lua.Contains("GetServerTime"), true);
            Expect("reload pulse", lua.Contains("SetAlpha"), true);
            Expect("pause link", lua.Contains("|Hahnywhere:pause|h[Pause until next hour]|h"), true);
            var toc = File.ReadAllText(Path.Combine(addons, "AHnywhere", "AHnywhere.toc"));
            var remindAt = toc.IndexOf("Remind.lua", StringComparison.Ordinal);
            var addonAt = toc.IndexOf("\nAHnywhere.lua", StringComparison.Ordinal);
            Expect("remind listed", remindAt >= 0, true);
            Expect("remind before addon", remindAt < addonAt, true);
            var remind = File.ReadAllText(Path.Combine(addons, "AHnywhere", "Remind.lua"));
            Expect("remind once", remind.Contains("AHnywhere_REMIND = -1"), true);
            Expect("remind normalize", SettingsStore.NormalizeRemind(null), -1);
            Expect("remind off", SettingsStore.NormalizeRemind(0), 0);
            Expect("remind junk", SettingsStore.NormalizeRemind(7), -1);
            SnapshotUpdater.InstallAddon(addons, "eu-pve-alliance", ignoreSavedPrices: true, remindSeconds: 120);
            Expect("remind two", File.ReadAllText(Path.Combine(addons, "AHnywhere", "Remind.lua")).Contains("AHnywhere_REMIND = 120"), true);
            var prices = File.ReadAllText(Path.Combine(addons, "AHnywhere_Data", "Prices.lua"));
            Expect("snapshot global", prices.Contains("AHnywhere_SNAPSHOT"), true);
            Expect("stub house", prices.Contains("house = 111"), true);
            Expect("stub label", prices.Contains("label = \"EU PvE Alliance\""), true);
            Expect("old snapshot global", prices.Contains("AHP_SNAPSHOT"), false);
            Expect("old addon removed", Directory.Exists(Path.Combine(addons, "AHP")), false);
            Expect("old data removed", Directory.Exists(Path.Combine(addons, "AHP_Data")), false);
            var migrated = File.ReadAllText(Path.Combine(saved, "AHnywhere.lua"));
            Expect("migrated db", migrated.Contains("AHnywhere_DB"), true);
            Expect("old db left behind", migrated.Contains("AHP_DB"), false);
        }
        finally
        {
            Directory.Delete(root, true);
        }

        Console.WriteLine("Self-test passed.");
        return true;
    }

    private static void Expect(string name, object? actual, object? expected)
    {
        var left = actual?.ToString() ?? "<null>";
        var right = expected?.ToString() ?? "<null>";
        if (left != right)
            throw new InvalidOperationException(name + " expected " + right + " but was " + left);
    }
}

internal sealed class HttpResult
{
    public int Status;
    public string Body = "";
    public string? LastModifiedRaw;
    public DateTime? LastModifiedUtc;
}

internal sealed class PollState
{
    [JsonPropertyName("auctionsLm")]
    public string? AuctionsLm { get; set; }
    [JsonPropertyName("commoditiesLm")]
    public string? CommoditiesLm { get; set; }
    [JsonPropertyName("updatedUnix")]
    public long UpdatedUnix { get; set; }
    [JsonPropertyName("ueSlug")]
    public string? UeSlug { get; set; }
    [JsonPropertyName("ueRegion")]
    public string? UeRegion { get; set; }
    [JsonPropertyName("market")]
    public string? Market { get; set; }
}

internal sealed class SnapshotUpdater
{
    private static readonly CultureInfo Inv = CultureInfo.InvariantCulture;
    private readonly HttpClient _http;
    private readonly Action<string> _log;
    private string? _token;
    private DateTime _tokenExpires = DateTime.MinValue;

    public SnapshotUpdater(Action<string> log)
    {
        _log = log;
        var handler = new HttpClientHandler
        {
            AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate
        };
        _http = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(180) };
        _http.DefaultRequestHeaders.UserAgent.ParseAdd("AHnywhere/1.0");
    }

    public static DateTime NextPollUtc(DateTime lastUtc, DateTime now, int retryMinutes)
    {
        var t = lastUtc.AddHours(1);
        while (t.AddMinutes(retryMinutes) < now)
            t = t.AddHours(1);
        return t;
    }

    public async Task<string> UpdateAsync(AppSettings settings, CancellationToken ct)
    {
        var dirError = SettingsStore.ValidateAddonDir(settings.WowAddonDir);
        if (dirError != null)
            throw new InvalidOperationException(dirError);
        if (string.IsNullOrWhiteSpace(settings.ClientId) || string.IsNullOrWhiteSpace(settings.ClientSecret))
            throw new InvalidOperationException("Enter a Battle.net client id and secret.");

        var addonDir = Path.GetFullPath(settings.WowAddonDir.Trim());
        var dataDir = SettingsStore.DataDir;
        Directory.CreateDirectory(dataDir);
        var state = ReadState(Path.Combine(dataDir, "state.json"));
        var market = ForeverMarkets.Find(settings.Market);
        if (market == null)
            throw new InvalidOperationException("Choose an auction house.");
        var sameMarket = string.Equals(state.Market, market.Id, StringComparison.OrdinalIgnoreCase);
        if (!sameMarket)
        {
            state.AuctionsLm = null;
            state.CommoditiesLm = null;
            state.UeSlug = null;
            state.UeRegion = null;
        }

        _log("Checking the " + market.Label + " snapshot.");
        var token = await TokenAsync(settings.ClientId.Trim(), settings.ClientSecret.Trim(), ct);
        var aucUrl = market.AuctionsUrl;
        var comUrl = market.CommoditiesUrl;
        var auc = await GetAsync(aucUrl, token, null, state.AuctionsLm, ct);
        if (auc.Status == 401)
        {
            _token = null;
            token = await TokenAsync(settings.ClientId.Trim(), settings.ClientSecret.Trim(), ct);
            auc = await GetAsync(aucUrl, token, null, state.AuctionsLm, ct);
        }
        var com = await GetAsync(comUrl, token, null, state.CommoditiesLm, ct);
        if (com.Status == 401)
        {
            _token = null;
            token = await TokenAsync(settings.ClientId.Trim(), settings.ClientSecret.Trim(), ct);
            com = await GetAsync(comUrl, token, null, state.CommoditiesLm, ct);
        }

        var aucPath = Path.Combine(dataDir, "auctions.json");
        var comPath = Path.Combine(dataDir, "commodities.json");
        var pricesPath = Path.Combine(dataDir, "Prices.lua");
        var luaRepo = FindRepoPrices();
        var existingPrices = File.Exists(pricesPath) ? pricesPath : luaRepo;
        if (auc.Status == 304 && com.Status == 304 && existingPrices != null && File.Exists(existingPrices))
        {
            Install(addonDir, existingPrices, market, settings.RemindSeconds);
            _log("Blizzard snapshot unchanged. AHnywhere copied to " + addonDir);
            return "unchanged";
        }
        if ((auc.Status != 200 && auc.Status != 304) || (com.Status != 200 && com.Status != 304))
        {
            _log("Blizzard auctions " + auc.Status + ", commodities " + com.Status + ".");
            return "failed";
        }

        string aucBody;
        string comBody;
        if (auc.Status == 304)
        {
            if (!File.Exists(aucPath))
                return "failed";
            aucBody = await File.ReadAllTextAsync(aucPath, ct);
        }
        else
        {
            aucBody = auc.Body;
        }
        if (com.Status == 304)
        {
            if (!File.Exists(comPath))
                return "failed";
            comBody = await File.ReadAllTextAsync(comPath, ct);
        }
        else
        {
            comBody = com.Body;
        }

        _log("Parsing " + market.Label + " listings...");
        var map = new Dictionary<long, PriceRec>();
        ImportBody(map, aucBody, commodity: false);
        ImportBody(map, comBody, commodity: true);
        var total = map.Values.Sum(r => r.Listings);

        var ue = new Dictionary<long, (long Price, long Qty)>();
        long? ueUpdated = null;
        var ueSlug = state.UeSlug;
        var ueRegion = state.UeRegion;
        if (!string.IsNullOrWhiteSpace(settings.UndermineApiKey))
        {
            try
            {
                var imported = await ImportUndermineAsync(settings.UndermineApiKey.Trim(), market, sameMarket ? ueSlug : null, sameMarket ? ueRegion : null, ct);
                ue = imported.Items;
                ueUpdated = imported.Updated;
                ueSlug = imported.Slug;
                ueRegion = imported.Region;
            }
            catch (Exception ex)
            {
                _log("Undermine skipped: " + ex.Message);
            }
        }
        else
        {
            _log("No Undermine key. Blizzard prices only.");
        }

        long updated = 0;
        foreach (var part in new[] { auc, com })
        {
            if (part.LastModifiedUtc is DateTime lm)
            {
                var unix = new DateTimeOffset(DateTime.SpecifyKind(lm, DateTimeKind.Utc)).ToUnixTimeSeconds();
                if (unix > updated)
                    updated = unix;
            }
        }
        if (updated <= 0)
            updated = DateTimeOffset.UtcNow.ToUnixTimeSeconds();

        var snapshotPath = Path.Combine(dataDir, "snapshot.json");
        await WriteSnapshotAsync(snapshotPath, market, updated, JsonArray(aucBody, "auctions"), JsonArray(comBody, "auctions"), ct);
        if (auc.Status == 200)
            await File.WriteAllTextAsync(aucPath, aucBody, Encoding.UTF8, ct);
        if (com.Status == 200)
            await File.WriteAllTextAsync(comPath, comBody, Encoding.UTF8, ct);

        await WritePricesAsync(pricesPath, market, map, ue, updated, ueUpdated, ueSlug, total, ct);
        if (luaRepo != null)
            File.Copy(pricesPath, luaRepo, true);
        Install(addonDir, pricesPath, market, settings.RemindSeconds);
        _log("Installed AHnywhere to " + addonDir);

        if (auc.Status == 200 && auc.LastModifiedRaw != null)
            state.AuctionsLm = auc.LastModifiedRaw;
        if (com.Status == 200 && com.LastModifiedRaw != null)
            state.CommoditiesLm = com.LastModifiedRaw;
        state.UpdatedUnix = updated;
        state.Market = market.Id;
        state.UeSlug = ueSlug;
        state.UeRegion = ueRegion;
        await File.WriteAllTextAsync(Path.Combine(dataDir, "state.json"), JsonSerializer.Serialize(state), ct);
        _log("Saved " + total + " listings, " + map.Count + " items. Type /reload in WoW.");
        return "updated";
    }

    public static DateTime? LatestStamp(PollState state)
    {
        DateTime? latest = null;
        foreach (var raw in new[] { state.AuctionsLm, state.CommoditiesLm })
        {
            if (string.IsNullOrWhiteSpace(raw))
                continue;
            if (!DateTimeOffset.TryParse(raw, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var dto))
                continue;
            var utc = dto.UtcDateTime;
            if (latest == null || utc > latest)
                latest = utc;
        }
        if (latest == null && state.UpdatedUnix > 0)
            latest = DateTimeOffset.FromUnixTimeSeconds(state.UpdatedUnix).UtcDateTime;
        return latest;
    }

    public static PollState ReadState(string path)
    {
        if (!File.Exists(path))
            return new PollState();
        return JsonSerializer.Deserialize<PollState>(File.ReadAllText(path)) ?? new PollState();
    }

    private async Task<string> TokenAsync(string clientId, string clientSecret, CancellationToken ct)
    {
        if (_token != null && DateTime.UtcNow < _tokenExpires)
            return _token;
        var pair = Convert.ToBase64String(Encoding.ASCII.GetBytes(clientId + ":" + clientSecret));
        using var req = new HttpRequestMessage(HttpMethod.Post, "https://oauth.battle.net/token");
        req.Headers.Authorization = new AuthenticationHeaderValue("Basic", pair);
        req.Content = new StringContent("grant_type=client_credentials", Encoding.UTF8, "application/x-www-form-urlencoded");
        using var resp = await _http.SendAsync(req, ct);
        var body = await resp.Content.ReadAsStringAsync(ct);
        if (resp.StatusCode != HttpStatusCode.OK)
            throw new InvalidOperationException("Battle.net token request failed (" + (int)resp.StatusCode + "). Check the client id and secret.");
        using var doc = JsonDocument.Parse(body);
        _token = doc.RootElement.GetProperty("access_token").GetString();
        var secs = doc.RootElement.TryGetProperty("expires_in", out var exp) && exp.TryGetInt32(out var s) ? s : 3600;
        if (secs < 120)
            secs = 3600;
        _tokenExpires = DateTime.UtcNow.AddSeconds(secs - 60);
        if (string.IsNullOrWhiteSpace(_token))
            throw new InvalidOperationException("Battle.net token response had no access_token.");
        return _token;
    }

    private async Task<HttpResult> GetAsync(string url, string? bearer, string? apiKey, string? ifModifiedSince, CancellationToken ct)
    {
        using var req = new HttpRequestMessage(HttpMethod.Get, url);
        if (!string.IsNullOrEmpty(bearer))
            req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
        if (!string.IsNullOrEmpty(apiKey))
            req.Headers.TryAddWithoutValidation("Authorization", "ApiKey " + apiKey);
        req.Headers.TryAddWithoutValidation("Accept", "application/json");
        if (!string.IsNullOrWhiteSpace(ifModifiedSince))
            req.Headers.IfModifiedSince = DateTimeOffset.Parse(ifModifiedSince, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal);
        using var resp = await _http.SendAsync(req, ct);
        var result = new HttpResult { Status = (int)resp.StatusCode };
        if (resp.StatusCode != HttpStatusCode.NotModified)
            result.Body = await resp.Content.ReadAsStringAsync(ct);
        if (resp.Content.Headers.LastModified is DateTimeOffset lm)
        {
            result.LastModifiedUtc = lm.UtcDateTime;
            result.LastModifiedRaw = lm.ToString("r", CultureInfo.InvariantCulture);
        }
        return result;
    }

    private static void ImportBody(Dictionary<long, PriceRec> map, string body, bool commodity)
    {
        if (string.IsNullOrWhiteSpace(body))
            return;
        using var doc = JsonDocument.Parse(body);
        if (!TryRows(doc.RootElement, out var rows))
            return;
        foreach (var row in rows.EnumerateArray())
        {
            if (!row.TryGetProperty("item", out var item) || !TryLong(item, "id", out var id))
                continue;
            if (!TryLong(row, "quantity", out var qty))
                continue;
            if (commodity)
            {
                if (!TryLong(row, "unit_price", out var unit) || unit <= 0)
                    PriceMath.AddStack(map, id, qty, null);
                else
                    PriceMath.AddStack(map, id, qty, unit * qty);
            }
            else if (!TryLong(row, "buyout", out var buyout) || buyout <= 0)
            {
                PriceMath.AddStack(map, id, qty, null);
            }
            else
            {
                PriceMath.AddStack(map, id, qty, buyout);
            }
        }
    }

    private static bool TryRows(JsonElement root, out JsonElement rows)
    {
        if (root.TryGetProperty("auctions", out rows) && rows.ValueKind == JsonValueKind.Array)
            return true;
        if (root.TryGetProperty("commodities", out rows) && rows.ValueKind == JsonValueKind.Array)
            return true;
        rows = default;
        return false;
    }

    private static bool TryLong(JsonElement el, string name, out long value)
    {
        value = 0;
        if (!el.TryGetProperty(name, out var prop))
            return false;
        if (prop.ValueKind == JsonValueKind.Number)
        {
            if (prop.TryGetInt64(out value))
                return true;
            value = (long)prop.GetDouble();
            return true;
        }
        return prop.ValueKind == JsonValueKind.String && long.TryParse(prop.GetString(), NumberStyles.Integer, Inv, out value);
    }

    private async Task<(Dictionary<long, (long Price, long Qty)> Items, long? Updated, string? Slug, string? Region)> ImportUndermineAsync(
        string apiKey, ForeverMarket market, string? cachedSlug, string? cachedRegion, CancellationToken ct)
    {
        var found = await FindSlugAsync(apiKey, market, cachedSlug, cachedRegion, ct);
        var items = new Dictionary<long, (long Price, long Qty)>();
        long? updated = null;
        foreach (var path in new[] { "items.json", "commodities.json" })
        {
            var resp = await GetAsync("https://api.undermine.exchange/v1/realm/" + found.Region + "/" + found.Slug + "/" + path, null, apiKey, null, ct);
            if (resp.Status == 404 && path == "commodities.json")
            {
                _log("Undermine has no realm commodities file for " + found.Slug + ". Stackables stay on the Blizzard snapshot.");
                continue;
            }
            if (resp.Status != 200)
                throw new InvalidOperationException("Undermine " + path + " returned " + resp.Status + ".");
            using var doc = JsonDocument.Parse(resp.Body);
            var added = ImportUeItems(items, doc.RootElement);
            var stamp = UeStamp(doc.RootElement);
            if (updated == null || (stamp != null && stamp > updated))
                updated = stamp;
            _log("Undermine " + path + ": " + added + " priced items.");
        }
        return (items, updated, found.Slug, found.Region);
    }

    private async Task<(string Slug, string Region)> FindSlugAsync(
        string apiKey, ForeverMarket market, string? cachedSlug, string? cachedRegion, CancellationToken ct)
    {
        var resp = await GetAsync("https://api.undermine.exchange/v1/static/realms.json", null, apiKey, null, ct);
        if (resp.Status != 200)
        {
            if (!string.IsNullOrWhiteSpace(cachedSlug))
            {
                _log("Undermine realm list returned " + resp.Status + ". Using saved slug " + cachedSlug + ".");
                return (cachedSlug, string.IsNullOrWhiteSpace(cachedRegion) ? market.Region : cachedRegion);
            }
            throw new InvalidOperationException("Undermine realm list returned " + resp.Status + ".");
        }
        using var doc = JsonDocument.Parse(resp.Body);
        var root = doc.RootElement;
        if (root.TryGetProperty("result", out var result))
            root = result;
        string? bestSlug = null;
        string? bestRegion = null;
        var bestScore = 0;
        if (root.TryGetProperty("realms", out var realms) && realms.ValueKind == JsonValueKind.Array)
        {
            foreach (var realm in realms.EnumerateArray())
            {
                var region = realm.TryGetProperty("region", out var r) ? r.GetString() : null;
                var name = realm.TryGetProperty("name", out var n) ? n.GetString() : null;
                var slug = realm.TryGetProperty("slug", out var s) ? s.GetString() : null;
                var score = ScoreUndermine(market, region, name, slug);
                if (score > bestScore && !string.IsNullOrWhiteSpace(slug) && !string.IsNullOrWhiteSpace(region))
                {
                    bestScore = score;
                    bestSlug = slug;
                    bestRegion = region;
                }
            }
        }
        if (bestSlug != null && bestRegion != null)
        {
            if (bestScore < 100)
                _log("Undermine had no realm named " + market.UndermineNames().First() + ". Using slug " + bestSlug + ".");
            return (bestSlug, bestRegion);
        }
        if (!string.IsNullOrWhiteSpace(cachedSlug))
            return (cachedSlug, string.IsNullOrWhiteSpace(cachedRegion) ? market.Region : cachedRegion);
        throw new InvalidOperationException("Undermine realm list has no realm for " + market.Label + ".");
    }

    private static int ScoreUndermine(ForeverMarket market, string? region, string? name, string? slug)
    {
        if (!RegionMatches(market, region))
            return 0;
        if (!string.IsNullOrWhiteSpace(name))
        {
            foreach (var preferred in market.UndermineNames())
            {
                if (string.Equals(name.Trim(), preferred, StringComparison.OrdinalIgnoreCase))
                    return 100;
            }
        }
        if (!string.IsNullOrWhiteSpace(slug))
        {
            var slugNorm = slug.Trim().ToLowerInvariant();
            foreach (var preferred in market.UndermineSlugs())
            {
                if (slugNorm == preferred)
                    return 80;
            }
            if (TokensMatch(market, slugNorm))
                return 50;
        }
        if (!string.IsNullOrWhiteSpace(name) && TokensMatch(market, name.Trim().ToLowerInvariant()))
            return 40;
        return 0;
    }

    private static bool RegionMatches(ForeverMarket market, string? region)
    {
        if (string.IsNullOrWhiteSpace(region))
            return false;
        if (market.Region == "eu")
            return region == "eu" || region == "euf";
        return region == "us" || region == "usf";
    }

    private static bool TokensMatch(ForeverMarket market, string text)
    {
        if (!text.Contains(market.Faction, StringComparison.Ordinal))
            return false;
        var pvp = text.Contains("pvp", StringComparison.Ordinal);
        var rp = HasRp(text);
        var pve = text.Contains("pve", StringComparison.Ordinal) || text.Contains("normal", StringComparison.Ordinal);
        return market.Ruleset switch
        {
            "pvp" => pvp && !rp,
            "rppvp" => pvp && rp,
            "rp" => rp && !pvp,
            _ => pve && !pvp && !rp
        };
    }

    private static bool HasRp(string text)
    {
        if (text.Contains("roleplay", StringComparison.Ordinal)
            || text.Contains("rppvp", StringComparison.Ordinal)
            || text.Contains("rp-pvp", StringComparison.Ordinal)
            || text.Contains("rp_pvp", StringComparison.Ordinal))
            return true;
        for (var i = 0; i < text.Length - 1; i++)
        {
            if (text[i] != 'r' || text[i + 1] != 'p')
                continue;
            var before = i == 0 || !char.IsLetter(text[i - 1]);
            var after = i + 2 >= text.Length || !char.IsLetter(text[i + 2]);
            if (before && after)
                return true;
        }
        return false;
    }

    private static int ImportUeItems(Dictionary<long, (long Price, long Qty)> target, JsonElement root)
    {
        if (root.TryGetProperty("result", out var result))
            root = result;
        JsonElement items;
        if (root.TryGetProperty("items", out items) && items.ValueKind == JsonValueKind.Object)
        { }
        else if (root.TryGetProperty("commodities", out items) && items.ValueKind == JsonValueKind.Object)
        { }
        else
            return 0;
        var added = 0;
        foreach (var prop in items.EnumerateObject())
        {
            var row = prop.Value;
            if (!TryLong(row, "quantity", out var qty) || qty <= 0)
                continue;
            if (!TryLong(row, "price", out var price) || price <= 0)
                continue;
            var id = TryLong(row, "item", out var itemId) && itemId > 0 ? itemId : 0;
            if (id <= 0 && !long.TryParse(prop.Name, NumberStyles.Integer, Inv, out id))
                continue;
            if (id <= 0 || target.ContainsKey(id))
                continue;
            target[id] = (price, qty);
            added++;
        }
        return added;
    }

    private static long? UeStamp(JsonElement root)
    {
        if (root.TryGetProperty("result", out var result))
            root = result;
        var stamp = root.TryGetProperty("snapshot", out var s) ? s.GetString() : null;
        if (string.IsNullOrWhiteSpace(stamp) && root.TryGetProperty("lastUpdated", out var u))
            stamp = u.GetString();
        if (string.IsNullOrWhiteSpace(stamp))
            return null;
        return DateTimeOffset.Parse(stamp, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal).ToUnixTimeSeconds();
    }

    private static async Task WriteSnapshotAsync(string path, ForeverMarket market, long updated, string auctions, string commodities, CancellationToken ct)
    {
        var tmp = path + ".tmp";
        await using (var fs = new StreamWriter(tmp, false, new UTF8Encoding(false)))
        {
            await fs.WriteAsync("{\"house\":" + market.HouseId.ToString(Inv)
                + ",\"region\":" + JsonQuote(market.Region)
                + ",\"ruleset\":" + JsonQuote(market.Ruleset)
                + ",\"faction\":" + JsonQuote(market.Faction)
                + ",\"label\":" + JsonQuote(market.Label)
                + ",\"gameMode\":" + market.GameMode.ToString(Inv)
                + ",\"cjKey\":" + JsonQuote(market.CjKey)
                + ",\"updated\":");
            await fs.WriteAsync(updated.ToString(Inv));
            await fs.WriteAsync(",\"auctions\":");
            await fs.WriteAsync(string.IsNullOrEmpty(auctions) ? "[]" : auctions);
            await fs.WriteAsync(",\"commodities\":");
            await fs.WriteAsync(string.IsNullOrEmpty(commodities) ? "[]" : commodities);
            await fs.WriteAsync("}");
        }
        File.Move(tmp, path, true);
        ct.ThrowIfCancellationRequested();
    }

    private static string JsonArray(string body, string key)
    {
        if (string.IsNullOrEmpty(body))
            return "[]";
        var needle = "\"" + key + "\"";
        var i = body.IndexOf(needle, StringComparison.Ordinal);
        if (i < 0 && key == "auctions")
        {
            key = "commodities";
            needle = "\"" + key + "\"";
            i = body.IndexOf(needle, StringComparison.Ordinal);
        }
        if (i < 0)
            return "[]";
        var start = body.IndexOf('[', i + needle.Length);
        var colon = body.IndexOf(':', i + needle.Length);
        if (start < 0 || colon < 0 || start > colon + 32)
            return "[]";
        var depth = 0;
        var inStr = false;
        var esc = false;
        for (var j = start; j < body.Length; j++)
        {
            var c = body[j];
            if (inStr)
            {
                if (esc) esc = false;
                else if (c == '\\') esc = true;
                else if (c == '"') inStr = false;
                continue;
            }
            if (c == '"') { inStr = true; continue; }
            if (c == '[') depth++;
            else if (c == ']')
            {
                depth--;
                if (depth == 0)
                    return body.Substring(start, j - start + 1);
            }
        }
        return "[]";
    }

    private static string JsonQuote(string value) =>
        "\"" + value.Replace("\\", "\\\\").Replace("\"", "\\\"") + "\"";

    private static string LuaQuote(string value) => JsonQuote(value);

    private static async Task WritePricesAsync(
        string path,
        ForeverMarket market,
        Dictionary<long, PriceRec> map,
        Dictionary<long, (long Price, long Qty)> ue,
        long updated,
        long? ueUpdated,
        string? ueSlug,
        int total,
        CancellationToken ct)
    {
        var tmp = path + ".tmp";
        var cj = new StringBuilder(";");
        await using (var fs = new StreamWriter(tmp, false, new UTF8Encoding(false)))
        {
            await fs.WriteLineAsync("-- Generated by AHnywhere. " + market.Label + ", Blizzard house " + market.HouseId.ToString(Inv) + ". Safe to overwrite.");
            await fs.WriteLineAsync("AHnywhere_SNAPSHOT = {");
            await fs.WriteLineAsync(" v = 1,");
            await fs.WriteLineAsync(" region = " + LuaQuote(market.Region) + ",");
            await fs.WriteLineAsync(" ruleset = " + LuaQuote(market.Ruleset) + ",");
            await fs.WriteLineAsync(" faction = " + LuaQuote(market.Faction) + ",");
            await fs.WriteLineAsync(" house = " + market.HouseId.ToString(Inv) + ",");
            await fs.WriteLineAsync(" label = " + LuaQuote(market.Label) + ",");
            await fs.WriteLineAsync(" gameMode = " + market.GameMode.ToString(Inv) + ",");
            await fs.WriteLineAsync(" cjKey = " + LuaQuote(market.CjKey) + ",");
            await fs.WriteLineAsync(" updated = " + updated.ToString(Inv) + ",");
            if (ueUpdated is long ueUnix)
                await fs.WriteLineAsync(" ueUpdated = " + ueUnix.ToString(Inv) + ",");
            if (!string.IsNullOrWhiteSpace(ueSlug))
            {
                var safe = new string(ueSlug.Where(ch => char.IsAsciiLetterOrDigit(ch) || ch == '-').ToArray());
                await fs.WriteLineAsync(" ueSlug = \"" + safe + "\",");
            }
            await fs.WriteLineAsync(" total = " + total.ToString(Inv) + ",");
            await fs.WriteLineAsync(" items = {");
            foreach (var id in map.Keys.OrderBy(k => k))
            {
                var nums = PriceMath.Numbers(map[id]);
                var parts = new List<string>();
                if (nums.Min is long min)
                    parts.Add("min=" + min.ToString(Inv));
                parts.Add("qty=" + nums.Qty.ToString(Inv));
                parts.Add("n=" + nums.N.ToString(Inv));
                if (nums.Med is long med)
                    parts.Add("med=" + med.ToString(Inv));
                if (nums.Avg is long avg)
                    parts.Add("avg=" + avg.ToString(Inv));
                if (nums.Ladder.Length > 0)
                    parts.Add("ladder={ " + string.Join(",", nums.Ladder.Select(n => n.ToString(Inv))) + " }");
                if (ue.TryGetValue(id, out var extra))
                {
                    parts.Add("uePrice=" + extra.Price.ToString(Inv));
                    parts.Add("ueQty=" + extra.Qty.ToString(Inv));
                }
                await fs.WriteLineAsync("  [" + id.ToString(Inv) + "] = {" + string.Join(",", parts) + "},");
                if (nums.Min is long cjMin && cjMin > 0 && nums.Qty > 0 && nums.N > 0)
                {
                    var cjMed = nums.Med is long m && m > 0 ? m : cjMin;
                    var cjAvg = nums.Avg is long a && a > 0 ? a : cjMin;
                    cj.Append(id.ToString(Inv)).Append(':')
                        .Append(cjMin.ToString(Inv)).Append(':')
                        .Append(nums.Qty.ToString(Inv)).Append(':')
                        .Append(nums.N.ToString(Inv)).Append(':')
                        .Append(cjMed.ToString(Inv)).Append(':')
                        .Append(cjAvg.ToString(Inv)).Append(';');
                }
            }
            await fs.WriteLineAsync(" },");
            await fs.WriteAsync(" cj = [[");
            await fs.WriteAsync(cj.ToString());
            await fs.WriteLineAsync("]],");
            await fs.WriteLineAsync("}");
        }
        File.Move(tmp, path, true);
        ct.ThrowIfCancellationRequested();
    }

    private static string StubPrices(ForeverMarket market) =>
        "-- Generated by AHnywhere. " + market.Label + ", Blizzard house " + market.HouseId.ToString(Inv) + ". No snapshot yet. Safe to overwrite.\r\n" +
        "AHnywhere_SNAPSHOT = {\r\n" +
        " v = 1,\r\n" +
        " region = " + LuaQuote(market.Region) + ",\r\n" +
        " ruleset = " + LuaQuote(market.Ruleset) + ",\r\n" +
        " faction = " + LuaQuote(market.Faction) + ",\r\n" +
        " house = " + market.HouseId.ToString(Inv) + ",\r\n" +
        " label = " + LuaQuote(market.Label) + ",\r\n" +
        " gameMode = " + market.GameMode.ToString(Inv) + ",\r\n" +
        " cjKey = " + LuaQuote(market.CjKey) + ",\r\n" +
        " items = {},\r\n" +
        "}\r\n";

    public static string InstallAddon(string addonDir, string? marketId, bool ignoreSavedPrices = false, int? remindSeconds = null)
    {
        var problem = SettingsStore.ValidateAddonDir(addonDir);
        if (problem != null)
            throw new InvalidOperationException(problem);
        var full = Path.GetFullPath(addonDir.Trim());
        var prices = Path.Combine(SettingsStore.DataDir, "Prices.lua");
        var saved = !ignoreSavedPrices && File.Exists(prices) ? prices : null;
        return Install(full, saved, ForeverMarkets.Find(marketId), remindSeconds);
    }

    private static string RemindLua(int? remindSeconds)
    {
        var value = SettingsStore.NormalizeRemind(remindSeconds);
        return "-- Generated by AHnywhere. Safe to overwrite.\r\n"
            + "AHnywhere_REMIND = " + value.ToString(Inv) + "\r\n";
    }

    private static string Install(string addonDir, string? pricesPath, ForeverMarket? market, int? remindSeconds = null)
    {
        var addon = Path.Combine(addonDir, "AHnywhere");
        var data = Path.Combine(addonDir, "AHnywhere_Data");
        Directory.CreateDirectory(addon);
        Directory.CreateDirectory(data);
        File.WriteAllText(Path.Combine(addon, "AHnywhere.toc"), ReadResource("AHnywhere.toc"));
        File.WriteAllText(Path.Combine(addon, "Remind.lua"), RemindLua(remindSeconds), new UTF8Encoding(false));
        File.WriteAllText(Path.Combine(addon, "AHnywhere.lua"), ReadResource("AHnywhere.lua"));
        File.WriteAllText(Path.Combine(addon, "CHANGELOG.md"), ReadResource("CHANGELOG.md"));
        File.WriteAllText(Path.Combine(data, "AHnywhere_Data.toc"), ReadResource("AHnywhere_Data.toc"));
        var pricesDest = Path.Combine(data, "Prices.lua");
        if (!string.IsNullOrEmpty(pricesPath) && File.Exists(pricesPath))
        {
            var text = File.ReadAllText(pricesPath).Replace("AHP_SNAPSHOT", "AHnywhere_SNAPSHOT");
            File.WriteAllText(pricesDest, text, new UTF8Encoding(false));
        }
        else if (!File.Exists(pricesDest) && market != null)
        {
            File.WriteAllText(pricesDest, StubPrices(market), new UTF8Encoding(false));
        }
        MigrateSavedVariables(addonDir);
        return RemoveLegacy(addonDir);
    }

    private static string ReadResource(string name)
    {
        using var stream = typeof(SnapshotUpdater).Assembly.GetManifestResourceStream(name)
            ?? throw new InvalidOperationException("Missing embedded addon file " + name + ".");
        using var reader = new StreamReader(stream, Encoding.UTF8);
        return reader.ReadToEnd();
    }

    private static string? FindRepoPrices()
    {
        var dir = AppContext.BaseDirectory;
        foreach (var candidate in new[]
        {
            Path.Combine(dir, "addon", "AHnywhere_Data"),
            Path.GetFullPath(Path.Combine(dir, "..", "addon", "AHnywhere_Data")),
            Path.GetFullPath(Path.Combine(dir, "..", "..", "addon", "AHnywhere_Data"))
        })
        {
            if (Directory.Exists(candidate))
                return Path.Combine(candidate, "Prices.lua");
        }
        return null;
    }

    private static void MigrateSavedVariables(string addonDir)
    {
        var accounts = Path.GetFullPath(Path.Combine(addonDir, "..", "..", "WTF", "Account"));
        if (!Directory.Exists(accounts))
            return;
        foreach (var account in Directory.GetDirectories(accounts))
        {
            var saved = Path.Combine(account, "SavedVariables");
            var source = Path.Combine(saved, "AHP.lua");
            var dest = Path.Combine(saved, "AHnywhere.lua");
            if (!File.Exists(source) || File.Exists(dest))
                continue;
            var text = File.ReadAllText(source).Replace("AHP_DB", "AHnywhere_DB");
            File.WriteAllText(dest, text);
        }
    }

    private static string RemoveLegacy(string addonDir)
    {
        var stuck = new List<string>();
        TryRemoveLegacy(Path.Combine(addonDir, "AHP"), "AHP.toc", "## Title: AHP", stuck);
        TryRemoveLegacy(Path.Combine(addonDir, "AHP_Data"), "AHP_Data.toc", "## Title: AHP Data", stuck);
        if (stuck.Count == 0)
            return "";
        return "AHnywhere is installed, but these old folders are still in use: "
            + string.Join(", ", stuck)
            + ". Close WoW, delete them, then /reload.";
    }

    private static void TryRemoveLegacy(string dir, string tocName, string titleLine, List<string> stuck)
    {
        var toc = Path.Combine(dir, tocName);
        if (!File.Exists(toc))
            return;
        var match = false;
        foreach (var line in File.ReadLines(toc))
        {
            var trimmed = line.Trim();
            if (trimmed.StartsWith("## Title:", StringComparison.Ordinal))
            {
                match = trimmed == titleLine;
                break;
            }
        }
        if (!match)
            return;
        try
        {
            Directory.Delete(dir, true);
        }
        catch (Exception)
        {
            stuck.Add(Path.GetFileName(dir));
        }
    }
}
