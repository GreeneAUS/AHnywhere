namespace AHnywhere;

internal sealed class PollLoop
{
    private readonly SnapshotUpdater _updater;
    private readonly Action<string, bool> _log;
    private readonly Action<string> _status;
    private readonly Action<DateTime?> _scan;
    private AppSettings _settings = new();
    private CancellationTokenSource? _cts;
    private CancellationTokenSource? _wait;
    private volatile bool _now;

    public PollLoop(Action<string, bool> log, Action<string> status, Action<DateTime?> scan)
    {
        _log = log;
        _status = status;
        _scan = scan;
        _updater = new SnapshotUpdater(line => _log(line, IsError(line)));
    }

    public void Start(AppSettings settings)
    {
        Stop();
        _settings = Clone(settings);
        _cts = new CancellationTokenSource();
        var token = _cts.Token;
        Task.Run(() => Loop(token));
    }

    public void Stop()
    {
        try { _cts?.Cancel(); } catch (ObjectDisposedException) { }
        try { _wait?.Cancel(); } catch (ObjectDisposedException) { }
    }

    public void Apply(AppSettings settings)
    {
        _settings = Clone(settings);
        UpdateNow();
    }

    public void UpdateNow()
    {
        _now = true;
        try { _wait?.Cancel(); } catch (ObjectDisposedException) { }
    }

    private async Task Loop(CancellationToken ct)
    {
        var opening = ForeverMarkets.Find(_settings.Market);
        if (opening == null)
            _log("Choose an auction house before prices can update.", false);
        else
            _log("AHnywhere is watching " + opening.Label + " (house " + opening.HouseId + ").", false);
        var dueNow = true;
        try
        {
            while (!ct.IsCancellationRequested)
            {
                var settings = _settings;
                if (!Ready(settings))
                {
                    _status("Add the AddOns folder and Battle.net keys, then Save.");
                    if (!await Delay(TimeSpan.FromSeconds(15), ct))
                        return;
                    continue;
                }

                if (ForeverMarkets.Find(settings.Market) == null)
                {
                    _status("Choose an auction house, then Save.");
                    if (!await Delay(TimeSpan.FromSeconds(15), ct))
                        return;
                    continue;
                }

                var statePath = Path.Combine(SettingsStore.DataDir, "state.json");
                var state = SnapshotUpdater.ReadState(statePath);
                var stamp = SnapshotUpdater.LatestStamp(state);
                _scan(stamp);
                if (!dueNow && stamp is DateTime last && !_now)
                {
                    var next = SnapshotUpdater.NextPollUtc(last, DateTime.UtcNow, 5);
                    if (next > DateTime.UtcNow.AddSeconds(2))
                    {
                        _status("Next check " + next.ToLocalTime().ToString("HH:mm"));
                        _log("Next check " + next.ToLocalTime().ToString("yyyy-MM-dd HH:mm") + " local.", false);
                        if (!await WaitUntil(next, ct))
                            return;
                    }
                }

                if (ct.IsCancellationRequested)
                    return;

                dueNow = false;
                var windowEnd = DateTime.UtcNow.AddMinutes(5);
                var result = "failed";
                while (!ct.IsCancellationRequested)
                {
                    _now = false;
                    try
                    {
                        _status("Checking Blizzard...");
                        result = await _updater.UpdateAsync(_settings, ct);
                    }
                    catch (OperationCanceledException) when (ct.IsCancellationRequested)
                    {
                        return;
                    }
                    catch (Exception ex)
                    {
                        _log(ex.Message, true);
                        result = "failed";
                    }

                    if (result == "updated" || result == "unchanged" || _now)
                        break;

                    var remain = windowEnd - DateTime.UtcNow;
                    if (remain.TotalSeconds < 1)
                    {
                        _log("This check window ended. The next one is an hour after the snapshot.", true);
                        break;
                    }

                    var wait = remain < TimeSpan.FromSeconds(30) ? remain : TimeSpan.FromSeconds(30);
                    _status("Retrying...");
                    _log("Retrying in " + Math.Max(1, (int)wait.TotalSeconds) + "s.", false);
                    if (!await Delay(wait, ct))
                        return;
                }

                state = SnapshotUpdater.ReadState(statePath);
                stamp = SnapshotUpdater.LatestStamp(state);
                _scan(stamp);
                if (result == "updated")
                    _status("Snapshot saved");
                else if (result == "unchanged")
                    _status("Snapshot unchanged");
                else
                    _status("Last check failed");
                if (stamp == null && !_now)
                {
                    _log("No snapshot time yet. Trying again in 60s.", false);
                    if (!await Delay(TimeSpan.FromSeconds(60), ct))
                        return;
                }
            }
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
        }
    }

    private async Task<bool> WaitUntil(DateTime utc, CancellationToken ct)
    {
        while (DateTime.UtcNow < utc && !_now)
        {
            var remain = utc - DateTime.UtcNow;
            if (remain <= TimeSpan.Zero)
                break;
            var slice = remain > TimeSpan.FromSeconds(60) ? TimeSpan.FromSeconds(60) : remain;
            if (!await Delay(slice, ct))
                return false;
        }
        return !ct.IsCancellationRequested;
    }

    private async Task<bool> Delay(TimeSpan slice, CancellationToken ct)
    {
        if (slice < TimeSpan.FromMilliseconds(200))
            slice = TimeSpan.FromMilliseconds(200);
        var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
        var previous = Interlocked.Exchange(ref _wait, linked);
        previous?.Dispose();
        try
        {
            await Task.Delay(slice, linked.Token);
            return true;
        }
        catch (OperationCanceledException)
        {
            return !ct.IsCancellationRequested;
        }
    }

    private static bool IsError(string line) =>
        line.StartsWith("Undermine skipped:", StringComparison.Ordinal)
        || line.StartsWith("Blizzard auctions ", StringComparison.Ordinal);

    private static bool Ready(AppSettings settings) =>
        SettingsStore.ValidateAddonDir(settings.WowAddonDir) == null
        && !string.IsNullOrWhiteSpace(settings.ClientId)
        && !string.IsNullOrWhiteSpace(settings.ClientSecret);

    private static AppSettings Clone(AppSettings settings) => new()
    {
        WowAddonDir = settings.WowAddonDir ?? "",
        ClientId = settings.ClientId ?? "",
        ClientSecret = settings.ClientSecret ?? "",
        UndermineApiKey = settings.UndermineApiKey ?? "",
        Market = settings.Market ?? "",
        RemindSeconds = settings.RemindSeconds,
        StartWithWindows = settings.StartWithWindows
    };
}
