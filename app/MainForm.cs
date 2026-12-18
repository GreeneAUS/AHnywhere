namespace AHnywhere;

internal sealed class MainForm : Form
{
    private const int RedR = 197;
    private const int RedG = 16;
    private const int RedB = 16;

    private readonly bool _hideOnStart;
    private readonly ComboBox _market = new();
    private readonly Label _marketCaption = new();
    private readonly TextBox _folder = new();
    private readonly TextBox _clientId = new();
    private readonly TextBox _secret = new();
    private readonly TextBox _undermine = new();
    private readonly CheckBox _startup = new();
    private readonly TextBox _logBox = new();
    private readonly Label _hint = new();
    private readonly Label _priceNote = new();
    private readonly Label _lastScan = new();
    private readonly Label _status = new();
    private readonly Label _folderCaption = new();
    private readonly Label _clientCaption = new();
    private readonly Label _secretCaption = new();
    private readonly Label _undermineCaption = new();
    private readonly ComboBox _remind = new();
    private readonly Label _remindCaption = new();
    private readonly CheckBox _showSecret = new();
    private readonly Panel _helpPanel = new();
    private readonly NotifyIcon _tray = new();
    private readonly System.Windows.Forms.Timer _scanTimer = new();
    private readonly PollLoop _poll;
    private Button _helpButton = null!;
    private Button _installButton = null!;
    private Button _saveButton = null!;
    private Button _updateButton = null!;
    private Button _trayButton = null!;
    private Button _logsButton = null!;
    private int _chromeBottom = 456;
    private bool _helpOpen;
    private bool _logsOpen;
    private bool _uiReady;
    private bool _unseenError;
    private bool _allowShow;
    private bool _exit;
    private bool _started;
    private bool _toldTray;
    private DateTime? _scanUtc;
    private string _statusText = "Idle";
    private Icon? _icon;

    public MainForm(bool startInTray)
    {
        var settings = SettingsStore.Load();
        _hideOnStart = startInTray && Ready(settings);
        _poll = new PollLoop(Log, SetStatus, SetScan);

        Text = "AHnywhere";
        ClientSize = new Size(560, 520);
        MinimumSize = new Size(560, 480);
        StartPosition = FormStartPosition.CenterScreen;
        BackColor = Color.FromArgb(32, 32, 36);
        ForeColor = Color.White;
        Font = new Font("Segoe UI", 9f);
        ShowInTaskbar = !_hideOnStart;

        _icon = LoadIcon();
        Icon = _icon;
        BuildTray();
        BuildUi(settings);
        _scanTimer.Interval = 30000;
        _scanTimer.Tick += (_, _) => _lastScan.Text = FormatScan(_scanUtc);
        _scanTimer.Start();
        FormClosing += OnFormClosing;
    }

    protected override void SetVisibleCore(bool value)
    {
        if (_hideOnStart && !_allowShow)
        {
            ShowInTaskbar = false;
            value = false;
            if (!IsHandleCreated)
                CreateHandle();
        }
        base.SetVisibleCore(value);
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        if (_started)
            return;
        _started = true;
        _poll.Start(ReadSettings());
        if (_hideOnStart)
            SetStatus("Running in the notification area.");
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        _scanTimer.Stop();
        _scanTimer.Dispose();
        _poll.Stop();
        _tray.Visible = false;
        _tray.Dispose();
        base.OnFormClosed(e);
    }

    private void BuildUi(AppSettings settings)
    {
        _hint.Text = "Choose a Forever auction house. The title-bar minimize button keeps AHnywhere on the taskbar. To tray hides the window and leaves the red icon in the notification area. Closing the window does that too. Right-click the icon to exit.";
        _hint.ForeColor = Color.FromArgb(210, 210, 210);
        _hint.AutoSize = false;
        Controls.Add(_hint);

        _priceNote.Text = "Blizzard updates auction prices once an hour. AHnywhere saves each new hour. In WoW, /reload loads them. A red /reload button flashes on the price list when the loaded prices are more than an hour old.";
        _priceNote.ForeColor = Color.FromArgb(255, 214, 214);
        _priceNote.Font = new Font("Segoe UI", 9f);
        _priceNote.AutoSize = false;
        Controls.Add(_priceNote);

        _lastScan.Text = "Last scan: none yet";
        _lastScan.ForeColor = Color.White;
        _lastScan.Font = new Font("Segoe UI", 11f, FontStyle.Bold);
        Controls.Add(_lastScan);

        _status.Text = "Idle";
        _status.ForeColor = Color.FromArgb(210, 210, 210);
        Controls.Add(_status);

        _marketCaption.Text = "Auction house";
        _marketCaption.ForeColor = Color.White;
        _marketCaption.AutoSize = true;
        _market.DropDownStyle = ComboBoxStyle.DropDownList;
        _market.FlatStyle = FlatStyle.Flat;
        _market.BackColor = Color.FromArgb(48, 48, 52);
        _market.ForeColor = Color.White;
        _market.Items.Add("Select an auction house");
        foreach (var market in ForeverMarkets.All)
            _market.Items.Add(market);
        var chosen = ForeverMarkets.Find(settings.Market);
        _market.SelectedItem = chosen ?? _market.Items[0];
        Controls.Add(_marketCaption);
        Controls.Add(_market);

        _helpButton = MakeButton("How to get API keys", 16, 12, 180, 28);
        _helpButton.Click += (_, _) => ToggleHelp();
        Controls.Add(_helpButton);
        BuildHelpPanel();
        Controls.Add(_helpPanel);

        StyleField(_folderCaption, "AddOns folder", _folder, settings.WowAddonDir);
        var browse = MakeButton("Browse", 16, 12, 76, 26);
        browse.Click += (_, _) => BrowseFolder();
        Controls.Add(browse);
        _folder.Tag = browse;

        StyleField(_clientCaption, "Battle.net client id", _clientId, settings.ClientId);
        StyleField(_secretCaption, "Battle.net client secret", _secret, settings.ClientSecret);
        _secret.UseSystemPasswordChar = true;
        _showSecret.Text = "Show";
        _showSecret.ForeColor = Color.White;
        _showSecret.AutoSize = true;
        _showSecret.CheckedChanged += (_, _) => _secret.UseSystemPasswordChar = !_showSecret.Checked;
        Controls.Add(_showSecret);

        StyleField(_undermineCaption, "Undermine API key (optional)", _undermine, settings.UndermineApiKey);
        _undermine.UseSystemPasswordChar = true;

        _remindCaption.Text = "Chat reminder";
        _remindCaption.ForeColor = Color.White;
        _remindCaption.AutoSize = true;
        _remind.DropDownStyle = ComboBoxStyle.DropDownList;
        _remind.FlatStyle = FlatStyle.Flat;
        _remind.BackColor = Color.FromArgb(48, 48, 52);
        _remind.ForeColor = Color.White;
        foreach (var choice in SettingsStore.RemindChoices)
            _remind.Items.Add(choice.Label);
        var remindValue = SettingsStore.NormalizeRemind(settings.RemindSeconds);
        var remindIndex = 1;
        for (var i = 0; i < SettingsStore.RemindChoices.Length; i++)
        {
            if (SettingsStore.RemindChoices[i].Seconds == remindValue)
                remindIndex = i;
        }
        _remind.SelectedIndex = remindIndex;
        Controls.Add(_remindCaption);
        Controls.Add(_remind);

        _startup.Text = "Start with Windows";
        _startup.ForeColor = Color.White;
        _startup.Checked = settings.StartWithWindows;
        _startup.AutoSize = true;
        Controls.Add(_startup);

        _saveButton = MakeButton("Save", 16, 12, 72, 32);
        _saveButton.Click += (_, _) => SaveSettings(restart: false);
        Controls.Add(_saveButton);

        _installButton = MakeButton("Install addon", 16, 12, 118, 32);
        _installButton.Click += (_, _) => InstallFromUi();
        Controls.Add(_installButton);

        _updateButton = MakeButton("Update now", 16, 12, 104, 32);
        _updateButton.Click += (_, _) =>
        {
            if (!SaveSettings(restart: false))
                return;
            _poll.UpdateNow();
        };
        Controls.Add(_updateButton);

        _trayButton = MakeButton("To tray", 16, 12, 76, 32);
        _trayButton.Click += (_, _) => HideToTray();
        Controls.Add(_trayButton);

        _logsButton = MakeButton("Logs", 16, 12, 100, 32);
        _logsButton.Click += (_, _) => ToggleLogs();
        Controls.Add(_logsButton);

        _logBox.Multiline = true;
        _logBox.ReadOnly = true;
        _logBox.ScrollBars = ScrollBars.Vertical;
        _logBox.BackColor = Color.FromArgb(24, 24, 28);
        _logBox.ForeColor = Color.FromArgb(220, 220, 220);
        _logBox.BorderStyle = BorderStyle.FixedSingle;
        _logBox.Font = new Font("Consolas", 9f);
        _logBox.Visible = false;
        Controls.Add(_logBox);

        _uiReady = true;
        ApplyHouseChrome();
        FitWindow();
        ShowSavedScan();
    }

    private void BuildHelpPanel()
    {
        _helpPanel.BackColor = Color.FromArgb(24, 24, 28);
        _helpPanel.Visible = false;
        AddHelpText("Auction house. Choose the Forever house to track, such as EU PvE Alliance or US RP PvP Horde. Prices update for that house only.");
        AddHelpText("Blizzard updates auction prices once an hour. AHnywhere saves each new hour. In WoW, /reload loads them. A red /reload button flashes on the price list when the loaded prices are more than an hour old. Chat reminder repeats that warning. Choose off, once per session, or every 1, 2, 5, 10, or 30 minutes. Save, then /reload. The repeating chat line has a Pause until next hour link.");
        AddHelpText("AddOns folder. The Forever client usually keeps addons in World of Warcraft\\_forever_\\Interface\\AddOns. Browse can start at the game folder. If that folder contains Interface\\AddOns, the app selects it for you.");
        AddHelpText("Battle.net client id and secret. Sign in, create a client, and set the redirect URL to https://localhost. Paste the Client ID and Client Secret into the fields below. This app uses that pair only to download public auction data.");
        AddHelpLink("Open the Battle.net client list", "https://develop.battle.net/access/clients");
        AddHelpText("Undermine key (optional). Sign in with Patreon and paste the free API key. Leave this blank to use Blizzard prices only.");
        AddHelpLink("Open Undermine Exchange", "https://undermine.exchange");
        AddHelpText("Click Install addon, enable AHnywhere at the character screen, then /reload in WoW after prices update. /ah opens the list.");
    }

    private void AddHelpText(string text)
    {
        var label = new Label
        {
            Text = text,
            ForeColor = Color.FromArgb(220, 220, 220),
            Font = new Font("Segoe UI", 9f),
            AutoSize = true,
            MaximumSize = new Size(480, 0)
        };
        _helpPanel.Controls.Add(label);
    }

    private void AddHelpLink(string text, string url)
    {
        var link = new LinkLabel
        {
            Text = text,
            AutoSize = true,
            Font = new Font("Segoe UI", 9f),
            BackColor = Color.FromArgb(24, 24, 28),
            LinkColor = Color.FromArgb(255, 160, 160),
            ActiveLinkColor = Color.White,
            VisitedLinkColor = Color.FromArgb(255, 160, 160),
            LinkBehavior = LinkBehavior.HoverUnderline
        };
        link.LinkClicked += (_, e) =>
        {
            if (e.Link != null)
                e.Link.Visited = true;
            OpenUrl(url);
        };
        _helpPanel.Controls.Add(link);
    }

    private static void OpenUrl(string url)
    {
        System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(url) { UseShellExecute = true });
    }

    private void StyleField(Label caption, string label, TextBox box, string value)
    {
        caption.Text = label;
        caption.ForeColor = Color.White;
        caption.AutoSize = true;
        box.Text = value ?? "";
        box.BackColor = Color.FromArgb(48, 48, 52);
        box.ForeColor = Color.White;
        box.BorderStyle = BorderStyle.FixedSingle;
        Controls.Add(caption);
        Controls.Add(box);
    }

    protected override void OnResize(EventArgs e)
    {
        base.OnResize(e);
        if (_uiReady)
            LayoutControls();
    }

    private void LayoutControls()
    {
        if (!_uiReady || ClientSize.Width < 200)
            return;
        var width = Math.Max(200, ClientSize.Width - 32);
        int y = 12;
        _hint.SetBounds(16, y, width, 52);
        y += 56;
        _priceNote.SetBounds(16, y, width, 52);
        y += 56;
        y = PlaceField(_marketCaption, _market, y, width);
        _lastScan.SetBounds(16, y, width, 24);
        y += 26;
        _status.SetBounds(16, y, width, 22);
        y += 28;
        _helpButton.SetBounds(16, y, 180, 28);
        y += 36;
        ReflowHelp(width);
        if (_helpOpen)
        {
            _helpPanel.SetBounds(16, y, width, _helpPanel.Height);
            _helpPanel.Visible = true;
            y += _helpPanel.Height + 8;
        }
        else
        {
            _helpPanel.Visible = false;
        }

        y = PlaceField(_folderCaption, _folder, y, Math.Max(120, width - 84));
        if (_folder.Tag is Button browse)
            browse.SetBounds(_folder.Right + 8, _folder.Top, 76, 26);

        y = PlaceField(_clientCaption, _clientId, y, width);
        y = PlaceField(_secretCaption, _secret, y, Math.Max(120, width - 72));
        _showSecret.Location = new Point(_secret.Right + 8, _secret.Top + 2);
        y = PlaceField(_undermineCaption, _undermine, y, width);
        y = PlaceField(_remindCaption, _remind, y, width);

        _startup.Location = new Point(16, y);
        y += 32;
        var x = 16;
        foreach (var button in new[] { _saveButton, _installButton, _updateButton, _trayButton, _logsButton })
        {
            button.Location = new Point(x, y);
            x += button.Width + 8;
        }
        _chromeBottom = y + 32;

        if (_logsOpen)
        {
            var top = _chromeBottom + 12;
            var height = Math.Max(80, ClientSize.Height - top - 16);
            _logBox.SetBounds(16, top, width, height);
            _logBox.Visible = true;
        }
        else
        {
            _logBox.Visible = false;
        }
    }

    private void ReflowHelp(int width)
    {
        var inner = Math.Max(160, width - 20);
        int y = 8;
        foreach (Control control in _helpPanel.Controls)
        {
            if (control is LinkLabel link)
            {
                var linkSize = link.GetPreferredSize(new Size(inner, int.MaxValue));
                link.SetBounds(10, y, linkSize.Width, linkSize.Height);
                y += linkSize.Height + 8;
                continue;
            }
            if (control is Label label)
            {
                label.MaximumSize = new Size(inner, 0);
                var size = label.GetPreferredSize(new Size(inner, int.MaxValue));
                label.SetBounds(10, y, inner, Math.Max(size.Height, 16));
                y += label.Height + 6;
            }
        }
        _helpPanel.Height = y + 6;
    }

    private static int PlaceField(Label caption, Control box, int y, int boxWidth)
    {
        caption.Location = new Point(16, y);
        box.SetBounds(16, y + 20, boxWidth, 26);
        return y + 54;
    }

    private int NeededClientHeight()
    {
        var logs = _logsOpen ? 156 : 0;
        var help = _helpOpen ? _helpPanel.Height + 8 : 0;
        return 12 + 56 + 56 + 54 + 26 + 28 + 36 + help + (54 * 5) + 32 + 32 + 16 + logs;
    }

    private void FitWindow()
    {
        ReflowHelp(Math.Max(200, ClientSize.Width - 32));
        var needed = NeededClientHeight();
        var chrome = Height > ClientSize.Height ? Height - ClientSize.Height : 40;
        MinimumSize = new Size(560, needed + chrome);
        ClientSize = new Size(Math.Max(ClientSize.Width, 560), needed);
        LayoutControls();
    }

    private Button MakeButton(string text, int x, int y, int w, int h)
    {
        var button = new Button
        {
            Text = text,
            Location = new Point(x, y),
            Size = new Size(w, h),
            FlatStyle = FlatStyle.Flat,
            BackColor = Color.FromArgb(RedR, RedG, RedB),
            ForeColor = Color.White,
            Cursor = Cursors.Hand
        };
        button.FlatAppearance.BorderSize = 0;
        return button;
    }

    private void BuildTray()
    {
        var menu = new ContextMenuStrip();
        menu.Items.Add("Open", null, (_, _) => ShowFromTray());
        menu.Items.Add("Update now", null, (_, _) =>
        {
            if (SaveSettings(restart: false))
                _poll.UpdateNow();
        });
        menu.Items.Add("Exit", null, (_, _) => ExitApp());

        _tray.Icon = _icon;
        _tray.Text = "AHnywhere";
        _tray.Visible = true;
        _tray.ContextMenuStrip = menu;
        _tray.MouseClick += (_, e) =>
        {
            if (e.Button == MouseButtons.Left)
                ShowFromTray();
        };
    }

    private void InstallFromUi()
    {
        if (SettingsStore.ValidateAddonDir(_folder.Text) != null)
        {
            BrowseFolder();
            if (SettingsStore.ValidateAddonDir(_folder.Text) != null)
                return;
        }
        SaveSettings(restart: false);
    }

    private void TryInstall(string dir)
    {
        try
        {
            var settings = ReadSettings();
            var warning = SnapshotUpdater.InstallAddon(dir, settings.Market, remindSeconds: settings.RemindSeconds);
            Log("Installed AHnywhere to " + dir.Trim() + ". Enable it in the addon list, then /reload in WoW.");
            if (!string.IsNullOrWhiteSpace(warning))
                Log(warning, true);
        }
        catch (Exception ex)
        {
            Log(ex.Message, true);
        }
    }

    private void BrowseFolder()
    {
        using var dialog = new FolderBrowserDialog
        {
            Description = "Select the Forever Interface\\AddOns folder",
            UseDescriptionForTitle = true
        };
        if (Directory.Exists(_folder.Text))
            dialog.InitialDirectory = _folder.Text;
        if (dialog.ShowDialog(this) != DialogResult.OK)
            return;
        _folder.Text = NormalizeAddonDir(dialog.SelectedPath);
    }

    private static string NormalizeAddonDir(string path)
    {
        var nested = Path.Combine(path, "Interface", "AddOns");
        if (Directory.Exists(nested))
            return nested;
        if (path.EndsWith("Interface", StringComparison.OrdinalIgnoreCase))
        {
            var addons = Path.Combine(path, "AddOns");
            if (Directory.Exists(addons))
                return addons;
        }
        return path;
    }

    private bool SaveSettings(bool restart)
    {
        var settings = ReadSettings();
        var problem = SettingsStore.ValidateAddonDir(settings.WowAddonDir);
        if (problem != null && !string.IsNullOrWhiteSpace(settings.WowAddonDir))
        {
            Log(problem, true);
            return false;
        }
        if (string.IsNullOrWhiteSpace(settings.ClientId) || string.IsNullOrWhiteSpace(settings.ClientSecret))
        {
            try
            {
                SettingsStore.Save(settings);
            }
            catch (Exception ex)
            {
                Log(ex.Message, true);
                return false;
            }
            if (problem == null)
                TryInstall(settings.WowAddonDir);
            Log("Saved. A Battle.net client id and secret are still required before prices can update.", true);
            if (ForeverMarkets.Find(settings.Market) == null)
                Log("Choose an auction house before prices can update.", true);
            ApplyHouseChrome();
            _poll.Apply(settings);
            return false;
        }
        if (problem != null)
        {
            Log(problem, true);
            return false;
        }
        try
        {
            SettingsStore.Save(settings);
        }
        catch (Exception ex)
        {
            Log(ex.Message, true);
            return false;
        }
        TryInstall(settings.WowAddonDir);
        ApplyHouseChrome();
        if (ForeverMarkets.Find(settings.Market) == null)
        {
            Log("Saved. Choose an auction house before prices can update.", true);
            _poll.Apply(settings);
            return false;
        }
        Log(settings.StartWithWindows
            ? "Saved. AHnywhere will start in the tray when you sign in."
            : "Saved.");
        if (restart)
            _poll.Start(settings);
        else
            _poll.Apply(settings);
        return true;
    }

    private void ApplyHouseChrome()
    {
        var label = _market.SelectedItem is ForeverMarket market ? market.Label : null;
        var tip = string.IsNullOrEmpty(label) ? "AHnywhere" : "AHnywhere " + label;
        _tray.Text = tip.Length > 127 ? tip.Substring(0, 127) : tip;
    }

    private AppSettings ReadSettings() => new()
    {
        WowAddonDir = _folder.Text.Trim(),
        ClientId = _clientId.Text.Trim(),
        ClientSecret = _secret.Text.Trim(),
        UndermineApiKey = _undermine.Text.Trim(),
        Market = _market.SelectedItem is ForeverMarket market ? market.Id : "",
        RemindSeconds = SelectedRemindSeconds(),
        StartWithWindows = _startup.Checked
    };

    private int SelectedRemindSeconds()
    {
        var index = _remind.SelectedIndex;
        if (index < 0 || index >= SettingsStore.RemindChoices.Length)
            return -1;
        return SettingsStore.RemindChoices[index].Seconds;
    }

    private static bool Ready(AppSettings settings) =>
        SettingsStore.ValidateAddonDir(settings.WowAddonDir) == null
        && !string.IsNullOrWhiteSpace(settings.ClientId)
        && !string.IsNullOrWhiteSpace(settings.ClientSecret);

    private void HideToTray()
    {
        ShowInTaskbar = false;
        Hide();
        if (_toldTray)
            return;
        _toldTray = true;
        _tray.BalloonTipTitle = "AHnywhere";
        _tray.BalloonTipText = "AHnywhere is still checking prices. Click the red icon to open it.";
        _tray.ShowBalloonTip(3000);
    }

    private void ShowFromTray()
    {
        _allowShow = true;
        ShowInTaskbar = true;
        Show();
        WindowState = FormWindowState.Normal;
        Activate();
    }

    private void ExitApp()
    {
        _exit = true;
        _poll.Stop();
        _tray.Visible = false;
        Close();
    }

    private void OnFormClosing(object? sender, FormClosingEventArgs e)
    {
        if (_exit || e.CloseReason == CloseReason.WindowsShutDown)
            return;
        e.Cancel = true;
        HideToTray();
    }

    private void ToggleHelp()
    {
        _helpOpen = !_helpOpen;
        _helpButton.Text = _helpOpen ? "Hide setup help" : "How to get API keys";
        FitWindow();
    }

    private void ToggleLogs()
    {
        _logsOpen = !_logsOpen;
        if (_logsOpen)
            _unseenError = false;
        _logsButton.Text = _logsOpen ? "Hide logs" : (_unseenError ? "Logs (error)" : "Logs");
        FitWindow();
        if (!_logsOpen)
            return;
        _logBox.SelectionStart = _logBox.TextLength;
        _logBox.ScrollToCaret();
    }

    private void ShowSavedScan()
    {
        try
        {
            var state = SnapshotUpdater.ReadState(Path.Combine(SettingsStore.DataDir, "state.json"));
            SetScan(SnapshotUpdater.LatestStamp(state));
        }
        catch (Exception ex)
        {
            Log("Could not read the last scan time. " + ex.Message, true);
        }
    }

    private void SetScan(DateTime? utc)
    {
        void Write()
        {
            if (IsDisposed)
                return;
            _scanUtc = utc;
            _lastScan.Text = FormatScan(utc);
            RefreshTray();
        }
        if (!IsHandleCreated || !InvokeRequired)
            Write();
        else
            Post(Write);
    }

    private static string FormatScan(DateTime? utc)
    {
        if (utc == null)
            return "Last scan: none yet";
        var local = DateTime.SpecifyKind(utc.Value, DateTimeKind.Utc).ToLocalTime();
        var age = DateTime.Now - local;
        var ago = age.TotalSeconds < 0 || age.TotalSeconds < 45
            ? "just now"
            : age.TotalMinutes < 60
                ? ((int)age.TotalMinutes) + "m ago"
                : age.TotalHours < 48
                    ? ((int)age.TotalHours) + "h ago"
                    : ((int)age.TotalDays) + "d ago";
        return "Last scan: " + local.ToString("d MMM yyyy, HH:mm") + " (" + ago + ")";
    }

    private void Log(string line, bool error = false)
    {
        if (IsDisposed)
            return;
        void Write()
        {
            if (IsDisposed)
                return;
            _logBox.AppendText(DateTime.Now.ToString("HH:mm:ss") + "  " + line + Environment.NewLine);
            if (!error || _logsOpen)
                return;
            _unseenError = true;
            _logsButton.Text = "Logs (error)";
        }
        if (!IsHandleCreated || !InvokeRequired)
            Write();
        else
            Post(Write);
    }

    private void SetStatus(string text)
    {
        if (IsDisposed)
            return;
        void Write()
        {
            if (IsDisposed)
                return;
            _statusText = text;
            _status.Text = text;
            RefreshTray();
        }
        if (!IsHandleCreated || !InvokeRequired)
            Write();
        else
            Post(Write);
    }

    private void RefreshTray()
    {
        var scan = _scanUtc == null
            ? "No scan yet"
            : "Scan " + DateTime.SpecifyKind(_scanUtc.Value, DateTimeKind.Utc).ToLocalTime().ToString("d MMM HH:mm");
        var tip = "AHnywhere " + scan + ". " + _statusText;
        _tray.Text = tip.Length > 120 ? tip.Substring(0, 120) : tip;
    }

    private void Post(Action write)
    {
        try
        {
            if (IsDisposed || !IsHandleCreated)
                return;
            if (InvokeRequired)
                BeginInvoke(write);
            else
                write();
        }
        catch (InvalidOperationException)
        {
        }
    }

    private static Icon LoadIcon()
    {
        try
        {
            var path = Application.ExecutablePath;
            if (!string.IsNullOrEmpty(path) && File.Exists(path))
            {
                var extracted = Icon.ExtractAssociatedIcon(path);
                if (extracted != null)
                    return extracted;
            }
        }
        catch (Exception)
        {
        }
        return MakeIcon();
    }

    private static Icon MakeIcon()
    {
        using var bmp = new Bitmap(32, 32);
        using (var g = Graphics.FromImage(bmp))
        {
            g.Clear(Color.FromArgb(RedR, RedG, RedB));
            using var font = new Font("Segoe UI", 9f, FontStyle.Bold);
            g.DrawString("AH", font, Brushes.White, 1, 7);
        }
        return Icon.FromHandle(bmp.GetHicon());
    }
}
