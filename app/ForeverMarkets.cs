namespace AHnywhere;

internal sealed class ForeverMarket
{
    public required string Id { get; init; }
    public required string Label { get; init; }
    public required string Region { get; init; }
    public required string Ruleset { get; init; }
    public required string Faction { get; init; }
    public required int HouseId { get; init; }
    public required int GameMode { get; init; }

    public string ApiHost => "https://" + Region + ".api.blizzard.com";
    public string Namespace => "dynamic-forever-" + Region;
    public string CjKey => "gm" + GameMode.ToString(System.Globalization.CultureInfo.InvariantCulture) + "-" + FactionName;
    public string FactionName => Faction == "horde" ? "Horde" : "Alliance";

    public string AuctionsUrl =>
        ApiHost + "/data/wow/ruleset/2/auctions/" + HouseId.ToString(System.Globalization.CultureInfo.InvariantCulture)
        + "?namespace=" + Namespace + "&locale=en_US";

    public string CommoditiesUrl =>
        ApiHost + "/data/wow/ruleset/2/auctions/" + HouseId.ToString(System.Globalization.CultureInfo.InvariantCulture)
        + "/commodities?namespace=" + Namespace + "&locale=en_US";

    public override string ToString() => Label;

    public IEnumerable<string> UndermineNames()
    {
        var region = Region.ToUpperInvariant();
        foreach (var rule in RulesetWords())
        {
            yield return rule + " " + FactionName + " " + region;
            yield return region + " " + rule + " " + FactionName;
        }
    }

    public IEnumerable<string> UndermineSlugs()
    {
        switch (Ruleset)
        {
            case "pve":
                yield return "pve-" + Faction;
                yield return "normal-" + Faction;
                yield break;
            case "rp":
                yield return "rp-" + Faction;
                yield return "roleplay-" + Faction;
                yield break;
            case "rppvp":
                yield return "rppvp-" + Faction;
                yield return "rp-pvp-" + Faction;
                yield return "roleplay-pvp-" + Faction;
                yield break;
            default:
                yield return "pvp-" + Faction;
                yield break;
        }
    }

    private IEnumerable<string> RulesetWords()
    {
        switch (Ruleset)
        {
            case "pve":
                yield return "PvE";
                yield return "Normal";
                yield break;
            case "rp":
                yield return "RP";
                yield return "Roleplay";
                yield break;
            case "rppvp":
                yield return "RP PvP";
                yield return "Roleplay PvP";
                yield return "RP-PvP";
                yield break;
            default:
                yield return "PvP";
                yield break;
        }
    }
}

internal static class ForeverMarkets
{
    private static readonly ForeverMarket[] Markets =
    [
        Make("us", "pvp", "alliance", "US PvP Alliance", 110, 14),
        Make("us", "pvp", "horde", "US PvP Horde", 113, 14),
        Make("us", "pve", "alliance", "US PvE Alliance", 111, 15),
        Make("us", "pve", "horde", "US PvE Horde", 114, 15),
        Make("us", "rp", "alliance", "US RP Alliance", 119, 16),
        Make("us", "rp", "horde", "US RP Horde", 120, 16),
        Make("us", "rppvp", "alliance", "US RP PvP Alliance", 123, 18),
        Make("us", "rppvp", "horde", "US RP PvP Horde", 124, 18),
        Make("eu", "pvp", "alliance", "EU PvP Alliance", 110, 14),
        Make("eu", "pvp", "horde", "EU PvP Horde", 113, 14),
        Make("eu", "pve", "alliance", "EU PvE Alliance", 111, 15),
        Make("eu", "pve", "horde", "EU PvE Horde", 114, 15),
        Make("eu", "rp", "alliance", "EU RP Alliance", 119, 16),
        Make("eu", "rp", "horde", "EU RP Horde", 120, 16),
        Make("eu", "rppvp", "alliance", "EU RP PvP Alliance", 123, 18),
        Make("eu", "rppvp", "horde", "EU RP PvP Horde", 124, 18),
    ];

    public static IReadOnlyList<ForeverMarket> All => Markets;

    public static ForeverMarket? Find(string? id)
    {
        if (string.IsNullOrWhiteSpace(id))
            return null;
        var want = id.Trim();
        foreach (var market in Markets)
        {
            if (string.Equals(market.Id, want, StringComparison.OrdinalIgnoreCase))
                return market;
        }
        return null;
    }

    private static ForeverMarket Make(string region, string ruleset, string faction, string label, int houseId, int gameMode) =>
        new()
        {
            Id = region + "-" + ruleset + "-" + faction,
            Label = label,
            Region = region,
            Ruleset = ruleset,
            Faction = faction,
            HouseId = houseId,
            GameMode = gameMode
        };
}
