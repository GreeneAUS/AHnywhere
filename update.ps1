# Forever auction updater.
# Downloads the auction house named by config.json "market"
# around the hourly refresh, then writes Interface\AddOns\AHnywhere_Data\Prices.lua.
#
# Setup:
#   copy config.example.json config.json
#   copy secrets.example.json secrets.json
#   Fill in the Battle.net client id/secret from https://develop.battle.net/access/clients
#   Optional: undermineApiKey from undermine.exchange (Patreon login, free key)
#   Set wowAddonDir in config.json to the Forever Interface\AddOns folder.
#   Set market to the house to track, such as eu-pve-alliance or us-rppvp-horde.
#
#   .\update.ps1           stay running and refresh every hour
#   .\update.ps1 -Once     download once (retries for 5 minutes on failure)
#   .\update.ps1 -SelfTest check the price math and exit

[CmdletBinding()]
param(
    [switch]$Once,
    [switch]$SelfTest
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = "Stop"

$script:TokenUrl = "https://oauth.battle.net/token"
$script:Inv = [Globalization.CultureInfo]::InvariantCulture
$script:Serializer = $null
$script:Http = $null
$script:Token = $null
$script:TokenExpires = [datetime]::MinValue

function Get-Serializer {
    if (-not $script:Serializer) {
        Add-Type -AssemblyName System.Web.Extensions
        $ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
        $ser.MaxJsonLength = 134217728
        $ser.RecursionLimit = 32
        $script:Serializer = $ser
    }
    return $script:Serializer
}

function Get-JsonProp($obj, [string]$name) {
    if ($null -eq $obj) { return $null }
    if ($obj -is [System.Collections.IDictionary]) {
        foreach ($key in @($obj.Keys)) {
            if ([string]$key -eq $name) { return $obj[$key] }
        }
        return $null
    }
    $prop = $obj.PSObject.Properties[$name]
    if ($prop) { return $prop.Value }
    return $null
}

function Convert-ToInt64($value) {
    if ($null -eq $value) { return $null }
    if ($value -is [string] -and $value.Trim() -eq "") { return $null }
    return [int64][Math]::Truncate([double]$value)
}

function Convert-ToUnix([datetime]$utc) {
    $kind = [datetime]::SpecifyKind($utc, [DateTimeKind]::Utc)
    $epoch = [datetime]::SpecifyKind([datetime]"1970-01-01T00:00:00", [DateTimeKind]::Utc)
    return [int64][Math]::Floor(($kind - $epoch).TotalSeconds)
}

function Convert-FromUnix([int64]$unix) {
    $epoch = [datetime]::SpecifyKind([datetime]"1970-01-01T00:00:00", [DateTimeKind]::Utc)
    return $epoch.AddSeconds($unix)
}

function Format-Int([int64]$value) {
    return $value.ToString($script:Inv)
}

function Get-NextPollUtc([datetime]$lastUtc, [datetime]$now, [int]$retryMinutes) {
    $t = $lastUtc.AddHours(1)
    while ($t.AddMinutes($retryMinutes) -lt $now) {
        $t = $t.AddHours(1)
    }
    return $t
}

function New-PriceMap {
    return New-Object "System.Collections.Generic.Dictionary[int64,object]"
}

function Add-AhStack($map, [int64]$itemId, [int64]$count, $stackCopper) {
    if ($itemId -le 0 -or $count -le 0) { return }
    if (-not $map.ContainsKey($itemId)) {
        $map[$itemId] = @{
            listings    = 0
            quantity    = [int64]0
            buyoutQty   = [int64]0
            buyoutTotal = [int64]0
            minUnit     = $null
            ladder      = New-Object "System.Collections.Generic.Dictionary[int64,int64]"
        }
    }
    $rec = $map[$itemId]
    $rec.listings = [int]$rec.listings + 1
    $rec.quantity = [int64]$rec.quantity + $count
    if ($null -eq $stackCopper) { return }
    $stack = Convert-ToInt64 $stackCopper
    if ($null -eq $stack -or $stack -le 0) { return }
    $unit = [double]$stack / [double]$count
    $rounded = [int64][Math]::Floor($unit + 0.5)
    if ($rounded -le 0) { return }
    if ($null -eq $rec.minUnit -or $unit -lt [double]$rec.minUnit) {
        $rec.minUnit = $unit
    }
    $rec.buyoutQty = [int64]$rec.buyoutQty + $count
    $rec.buyoutTotal = [int64]$rec.buyoutTotal + $stack
    $ladder = $rec.ladder
    $prev = [int64]0
    if ($ladder.ContainsKey($rounded)) { $prev = $ladder[$rounded] }
    $ladder[$rounded] = $prev + $count
}

function Import-AhRows($map, $rows, [bool]$commodity) {
    if ($null -eq $rows) { return }
    foreach ($row in $rows) {
        $item = Get-JsonProp $row "item"
        $id = Convert-ToInt64 (Get-JsonProp $item "id")
        $qty = Convert-ToInt64 (Get-JsonProp $row "quantity")
        if ($null -eq $id -or $null -eq $qty) { continue }
        if ($commodity) {
            $unit = Convert-ToInt64 (Get-JsonProp $row "unit_price")
            if ($null -eq $unit -or $unit -le 0) {
                Add-AhStack $map $id $qty $null
            } else {
                Add-AhStack $map $id $qty ($unit * $qty)
            }
        } else {
            $buyout = Convert-ToInt64 (Get-JsonProp $row "buyout")
            if ($null -eq $buyout -or $buyout -le 0) {
                Add-AhStack $map $id $qty $null
            } else {
                Add-AhStack $map $id $qty $buyout
            }
        }
    }
}

function Import-ListingBody($map, [string]$body, [bool]$commodity) {
    if ([string]::IsNullOrWhiteSpace($body)) { return }
    $parsed = (Get-Serializer).DeserializeObject($body)
    $rows = Get-JsonProp $parsed "auctions"
    if ($null -eq $rows) { $rows = Get-JsonProp $parsed "commodities" }
    Import-AhRows $map $rows $commodity
}

function Get-PriceMedian($ladder, [int64]$buyoutQty) {
    if ($buyoutQty -le 0 -or $ladder.Count -eq 0) { return $null }
    $prices = @($ladder.Keys | Sort-Object)
    $acc = [int64]0
    $half = [double]$buyoutQty / 2.0
    foreach ($price in $prices) {
        $acc += [int64]$ladder[$price]
        if ([double]$acc -ge $half) { return [int64]$price }
    }
    return [int64]$prices[$prices.Count - 1]
}

function Get-PriceLadder($ladder) {
    $flat = New-Object "System.Collections.Generic.List[int64]"
    if ($null -eq $ladder -or $ladder.Count -eq 0) { return ,$flat.ToArray() }
    $prices = @($ladder.Keys | Sort-Object)
    $n = $prices.Count
    $limit = $n
    if ($n -ge 40) { $limit = 39 }
    for ($i = 0; $i -lt $limit; $i++) {
        $price = [int64]$prices[$i]
        $flat.Add($price)
        $flat.Add([int64]$ladder[$price])
    }
    if ($n -ge 40) {
        $qty = [int64]0
        $value = [int64]0
        for ($i = 39; $i -lt $n; $i++) {
            $price = [int64]$prices[$i]
            $q = [int64]$ladder[$price]
            $qty += $q
            $value += ($q * $price)
        }
        if ($qty -gt 0) {
            $flat.Add([int64][Math]::Floor(([double]$value / [double]$qty) + 0.5))
            $flat.Add($qty)
        }
    }
    return ,$flat.ToArray()
}

function Get-RowNumbers($rec) {
    $min = $null
    $avg = $null
    $med = $null
    if ($null -ne $rec.minUnit) {
        $min = [int64][Math]::Floor([double]$rec.minUnit + 0.5)
        if ($min -le 0) { $min = $null }
    }
    if ([int64]$rec.buyoutQty -gt 0 -and $null -ne $min) {
        $avg = [int64][Math]::Floor(([double]$rec.buyoutTotal / [double]$rec.buyoutQty) + 0.5)
        $med = Get-PriceMedian $rec.ladder ([int64]$rec.buyoutQty)
        if ($null -eq $med -or $med -le 0) { $med = $min }
        if ($null -eq $avg -or $avg -le 0) { $avg = $min }
    }
    return @{
        min    = $min
        avg    = $avg
        med    = $med
        qty    = [int64]$rec.quantity
        n      = [int]$rec.listings
        ladder = Get-PriceLadder $rec.ladder
    }
}

function Slice-JsonArray([string]$body, [int]$start) {
    $depth = 0
    $inStr = $false
    $esc = $false
    for ($j = $start; $j -lt $body.Length; $j++) {
        $c = $body[$j]
        if ($inStr) {
            if ($esc) { $esc = $false }
            elseif ($c -eq "\") { $esc = $true }
            elseif ($c -eq '"') { $inStr = $false }
            continue
        }
        if ($c -eq '"') { $inStr = $true; continue }
        if ($c -eq "[") { $depth++ }
        elseif ($c -eq "]") {
            $depth--
            if ($depth -eq 0) { return $body.Substring($start, $j - $start + 1) }
        }
    }
    return "[]"
}

function Get-JsonArrayText([string]$body, [string]$key) {
    if ([string]::IsNullOrEmpty($body)) { return "[]" }
    $needle = '"' + $key + '"'
    $i = $body.IndexOf($needle)
    if ($i -lt 0) { return "[]" }
    $start = $body.IndexOf("[", $i + $needle.Length)
    if ($start -lt 0) { return "[]" }
    $colon = $body.IndexOf(":", $i + $needle.Length)
    if ($colon -lt 0 -or $start -gt ($colon + 32)) { return "[]" }
    return Slice-JsonArray $body $start
}

function Get-ForeverMarkets {
    $rows = @(
        @{ id = "us-pvp-alliance"; label = "US PvP Alliance"; region = "us"; ruleset = "pvp"; faction = "alliance"; house = 110; gameMode = 14 },
        @{ id = "us-pvp-horde"; label = "US PvP Horde"; region = "us"; ruleset = "pvp"; faction = "horde"; house = 113; gameMode = 14 },
        @{ id = "us-pve-alliance"; label = "US PvE Alliance"; region = "us"; ruleset = "pve"; faction = "alliance"; house = 111; gameMode = 15 },
        @{ id = "us-pve-horde"; label = "US PvE Horde"; region = "us"; ruleset = "pve"; faction = "horde"; house = 114; gameMode = 15 },
        @{ id = "us-rp-alliance"; label = "US RP Alliance"; region = "us"; ruleset = "rp"; faction = "alliance"; house = 119; gameMode = 16 },
        @{ id = "us-rp-horde"; label = "US RP Horde"; region = "us"; ruleset = "rp"; faction = "horde"; house = 120; gameMode = 16 },
        @{ id = "us-rppvp-alliance"; label = "US RP PvP Alliance"; region = "us"; ruleset = "rppvp"; faction = "alliance"; house = 123; gameMode = 18 },
        @{ id = "us-rppvp-horde"; label = "US RP PvP Horde"; region = "us"; ruleset = "rppvp"; faction = "horde"; house = 124; gameMode = 18 },
        @{ id = "eu-pvp-alliance"; label = "EU PvP Alliance"; region = "eu"; ruleset = "pvp"; faction = "alliance"; house = 110; gameMode = 14 },
        @{ id = "eu-pvp-horde"; label = "EU PvP Horde"; region = "eu"; ruleset = "pvp"; faction = "horde"; house = 113; gameMode = 14 },
        @{ id = "eu-pve-alliance"; label = "EU PvE Alliance"; region = "eu"; ruleset = "pve"; faction = "alliance"; house = 111; gameMode = 15 },
        @{ id = "eu-pve-horde"; label = "EU PvE Horde"; region = "eu"; ruleset = "pve"; faction = "horde"; house = 114; gameMode = 15 },
        @{ id = "eu-rp-alliance"; label = "EU RP Alliance"; region = "eu"; ruleset = "rp"; faction = "alliance"; house = 119; gameMode = 16 },
        @{ id = "eu-rp-horde"; label = "EU RP Horde"; region = "eu"; ruleset = "rp"; faction = "horde"; house = 120; gameMode = 16 },
        @{ id = "eu-rppvp-alliance"; label = "EU RP PvP Alliance"; region = "eu"; ruleset = "rppvp"; faction = "alliance"; house = 123; gameMode = 18 },
        @{ id = "eu-rppvp-horde"; label = "EU RP PvP Horde"; region = "eu"; ruleset = "rppvp"; faction = "horde"; house = 124; gameMode = 18 }
    )
    foreach ($row in $rows) {
        $factionName = "Alliance"
        if ($row.faction -eq "horde") { $factionName = "Horde" }
        $row.cjKey = "gm$($row.gameMode)-$factionName"
        $row.namespace = "dynamic-forever-$($row.region)"
        $row.apiHost = "https://$($row.region).api.blizzard.com"
    }
    return $rows
}

function Get-ForeverMarket([string]$id) {
    if ([string]::IsNullOrWhiteSpace($id)) { return $null }
    $want = $id.Trim().ToLowerInvariant()
    foreach ($row in (Get-ForeverMarkets)) {
        if ($row.id -eq $want) { return $row }
    }
    return $null
}

function Write-SnapshotFile([string]$path, [int64]$updated, [string]$auctionsJson, [string]$commoditiesJson, $market) {
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $tmp = $path + ".tmp"
    $dir = Split-Path -Parent $path
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $fs = New-Object System.IO.StreamWriter($tmp, $false, $utf8)
    try {
        $fs.Write(('{{"house":{0},"region":"{1}","ruleset":"{2}","faction":"{3}","label":"{4}","gameMode":{5},"cjKey":"{6}","updated":' -f $market.house, $market.region, $market.ruleset, $market.faction, $market.label, $market.gameMode, $market.cjKey))
        $fs.Write((Format-Int $updated))
        $fs.Write(',"auctions":')
        $fs.Write($(if ($auctionsJson) { $auctionsJson } else { "[]" }))
        $fs.Write(',"commodities":')
        $fs.Write($(if ($commoditiesJson) { $commoditiesJson } else { "[]" }))
        $fs.Write("}")
    } finally {
        $fs.Dispose()
    }
    Move-Item -Force -Path $tmp -Destination $path
}

function Write-PricesLua([string]$path, $map, $ueByItem, [int64]$updated, $ueUpdated, [string]$ueSlug, [int]$total, $market) {
    $ids = @($map.Keys | Sort-Object)
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $tmp = $path + ".tmp"
    $dir = Split-Path -Parent $path
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $fs = New-Object System.IO.StreamWriter($tmp, $false, $utf8)
    $cj = New-Object System.Text.StringBuilder
    [void]$cj.Append(";")
    try {
        $fs.WriteLine("-- Generated by update.ps1. $($market.label), Blizzard house $($market.house). Safe to overwrite.")
        $fs.WriteLine("AHnywhere_SNAPSHOT = {")
        $fs.WriteLine(" v = 1,")
        $fs.WriteLine(" region = `"$($market.region)`",")
        $fs.WriteLine(" ruleset = `"$($market.ruleset)`",")
        $fs.WriteLine(" faction = `"$($market.faction)`",")
        $fs.WriteLine(" house = $($market.house),")
        $fs.WriteLine(" label = `"$($market.label)`",")
        $fs.WriteLine(" gameMode = $($market.gameMode),")
        $fs.WriteLine(" cjKey = `"$($market.cjKey)`",")
        $fs.WriteLine(" updated = $(Format-Int $updated),")
        if ($null -ne $ueUpdated) {
            $fs.WriteLine(" ueUpdated = $(Format-Int ([int64]$ueUpdated)),")
        }
        if ($ueSlug) {
            $safe = ($ueSlug -replace '[^a-z0-9-]', "")
            $fs.WriteLine(" ueSlug = `"$safe`",")
        }
        $fs.WriteLine(" total = $total,")
        $fs.WriteLine(" items = {")
        foreach ($id in $ids) {
            $nums = Get-RowNumbers $map[$id]
            $parts = New-Object System.Collections.Generic.List[string]
            if ($null -ne $nums.min) { $parts.Add("min=$(Format-Int $nums.min)") }
            $parts.Add("qty=$(Format-Int $nums.qty)")
            $parts.Add("n=$($nums.n)")
            if ($null -ne $nums.med) { $parts.Add("med=$(Format-Int $nums.med)") }
            if ($null -ne $nums.avg) { $parts.Add("avg=$(Format-Int $nums.avg)") }
            if ($nums.ladder.Count -gt 0) {
                $bits = @()
                foreach ($n in $nums.ladder) { $bits += (Format-Int $n) }
                $parts.Add("ladder={ $($bits -join ',') }")
            }
            if ($null -ne $ueByItem -and $ueByItem.ContainsKey([int64]$id)) {
                $ue = $ueByItem[[int64]$id]
                $parts.Add("uePrice=$(Format-Int ([int64]$ue.price))")
                $parts.Add("ueQty=$(Format-Int ([int64]$ue.qty))")
            }
            $fs.WriteLine("  [$(Format-Int $id)] = {$($parts -join ',')},")
            if ($null -ne $nums.min -and $nums.min -gt 0 -and $nums.qty -gt 0 -and $nums.n -gt 0) {
                $med = $nums.med
                $avg = $nums.avg
                if ($null -eq $med -or $med -le 0) { $med = $nums.min }
                if ($null -eq $avg -or $avg -le 0) { $avg = $nums.min }
                [void]$cj.Append((Format-Int $id))
                [void]$cj.Append(":")
                [void]$cj.Append((Format-Int $nums.min))
                [void]$cj.Append(":")
                [void]$cj.Append((Format-Int $nums.qty))
                [void]$cj.Append(":")
                [void]$cj.Append("$($nums.n)")
                [void]$cj.Append(":")
                [void]$cj.Append((Format-Int $med))
                [void]$cj.Append(":")
                [void]$cj.Append((Format-Int $avg))
                [void]$cj.Append(";")
            }
        }
        $fs.WriteLine(" },")
        $fs.Write(" cj = [[")
        $fs.Write($cj.ToString())
        $fs.WriteLine("]],")
        $fs.WriteLine("}")
    } finally {
        $fs.Dispose()
    }
    Move-Item -Force -Path $tmp -Destination $path
}

function Install-Addons([string]$repoRoot, [string]$wowAddonDir) {
    foreach ($name in @("AHnywhere", "AHnywhere_Data")) {
        $src = Join-Path $repoRoot "addon\$name"
        if (-not (Test-Path $src)) { throw "Missing addon folder $src" }
        if ($wowAddonDir) {
            $dst = Join-Path $wowAddonDir $name
            New-Item -ItemType Directory -Force -Path $dst | Out-Null
            Copy-Item -Path (Join-Path $src "*") -Destination $dst -Force
        }
    }
}

function Read-JsonFile([string]$path) {
    if (-not (Test-Path $path)) { return $null }
    return (Get-Content -Raw -Path $path | ConvertFrom-Json)
}

function Get-AppConfig {
    $path = Join-Path $PSScriptRoot "config.json"
    if (-not (Test-Path $path)) {
        throw "Missing config.json. Copy config.example.json to config.json and set wowAddonDir."
    }
    $cfg = Get-Content -Raw -Path $path | ConvertFrom-Json
    $dir = [string](Get-JsonProp $cfg "wowAddonDir")
    if ([string]::IsNullOrWhiteSpace($dir)) { throw "config.json needs wowAddonDir." }
    $full = [IO.Path]::GetFullPath($dir.Trim())
    if ($full -match '(?i)\\WTF(\\|$)|\\SavedVariables(\\|$)') {
        throw "wowAddonDir must be the Interface\AddOns folder, not WTF or SavedVariables."
    }
    $market = Get-ForeverMarket ([string](Get-JsonProp $cfg "market"))
    if (-not $market) {
        throw "Set market in config.json to the Forever auction house to track, such as eu-pve-alliance or us-rppvp-horde."
    }
    $retryMinutes = Convert-ToInt64 (Get-JsonProp $cfg "retryMinutes")
    $retrySeconds = Convert-ToInt64 (Get-JsonProp $cfg "retrySeconds")
    if ($null -eq $retryMinutes -or $retryMinutes -lt 1) { $retryMinutes = 5 }
    if ($null -eq $retrySeconds -or $retrySeconds -lt 5) { $retrySeconds = 30 }
    return @{
        wowAddonDir  = $full
        retryMinutes = [int]$retryMinutes
        retrySeconds = [int]$retrySeconds
        market       = $market
    }
}

function Get-Secrets {
    $path = Join-Path $PSScriptRoot "secrets.json"
    if (-not (Test-Path $path)) {
        throw "Missing secrets.json. Copy secrets.example.json and add a Battle.net client id and secret."
    }
    $sec = Get-Content -Raw -Path $path | ConvertFrom-Json
    $id = [string](Get-JsonProp $sec "clientId")
    $secret = [string](Get-JsonProp $sec "clientSecret")
    if ([string]::IsNullOrWhiteSpace($id) -or [string]::IsNullOrWhiteSpace($secret)) {
        throw "secrets.json needs clientId and clientSecret from https://develop.battle.net/access/clients"
    }
    return @{
        clientId        = $id.Trim()
        clientSecret    = $secret.Trim()
        undermineApiKey = ([string](Get-JsonProp $sec "undermineApiKey")).Trim()
    }
}

function Get-Http {
    if (-not $script:Http) {
        try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
        Add-Type -AssemblyName System.Net.Http
        $handler = New-Object System.Net.Http.HttpClientHandler
        $handler.AutomaticDecompression = [Net.DecompressionMethods]::GZip -bor [Net.DecompressionMethods]::Deflate
        $client = New-Object System.Net.Http.HttpClient($handler)
        $client.Timeout = [TimeSpan]::FromSeconds(180)
        $client.DefaultRequestHeaders.UserAgent.ParseAdd("AHnywhere/1.0")
        $script:Http = $client
    }
    return $script:Http
}

function Invoke-AhRequest([string]$url, [string]$bearer, [string]$apiKey, [string]$ifModifiedSince) {
    $client = Get-Http
    $req = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Get, $url)
    try {
        if ($bearer) {
            $req.Headers.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", $bearer)
        }
        if ($apiKey) {
            [void]$req.Headers.TryAddWithoutValidation("Authorization", "ApiKey $apiKey")
        }
        [void]$req.Headers.TryAddWithoutValidation("Accept", "application/json")
        if ($ifModifiedSince) {
            $req.Headers.IfModifiedSince = [DateTimeOffset]::Parse($ifModifiedSince)
        }
        $resp = $client.SendAsync($req).GetAwaiter().GetResult()
        try {
            $status = [int]$resp.StatusCode
            $body = ""
            if ($status -ne 304) {
                $body = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            }
            $lmRaw = $null
            $lmUtc = $null
            if ($resp.Content.Headers.LastModified) {
                $dto = $resp.Content.Headers.LastModified.Value
                $lmUtc = $dto.UtcDateTime
                $lmRaw = $dto.ToString("r")
            }
            return @{ status = $status; body = $body; lastModifiedRaw = $lmRaw; lastModifiedUtc = $lmUtc }
        } finally {
            $resp.Dispose()
        }
    } finally {
        $req.Dispose()
    }
}

function Get-BlizzardToken([string]$clientId, [string]$clientSecret) {
    if ($script:Token -and [datetime]::UtcNow -lt $script:TokenExpires) { return $script:Token }
    $pair = "{0}:{1}" -f $clientId, $clientSecret
    $basic = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes($pair))
    $client = Get-Http
    $req = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Post, $script:TokenUrl)
    try {
        $req.Headers.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue("Basic", $basic)
        $req.Content = New-Object System.Net.Http.StringContent("grant_type=client_credentials", [Text.Encoding]::UTF8, "application/x-www-form-urlencoded")
        $resp = $client.SendAsync($req).GetAwaiter().GetResult()
        try {
            $body = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            if ([int]$resp.StatusCode -ne 200) {
                throw "Battle.net token request failed ($([int]$resp.StatusCode)). Check clientId and clientSecret."
            }
            $parsed = (Get-Serializer).DeserializeObject($body)
            $script:Token = [string](Get-JsonProp $parsed "access_token")
            $secs = Convert-ToInt64 (Get-JsonProp $parsed "expires_in")
            if ($null -eq $secs -or $secs -lt 120) { $secs = 3600 }
            $script:TokenExpires = [datetime]::UtcNow.AddSeconds($secs - 60)
            if ([string]::IsNullOrWhiteSpace($script:Token)) { throw "Battle.net token response had no access_token." }
            return $script:Token
        } finally {
            $resp.Dispose()
        }
    } finally {
        $req.Dispose()
    }
}

function Get-ListingRows($parsed) {
    $rows = Get-JsonProp $parsed "auctions"
    if ($null -eq $rows) { $rows = Get-JsonProp $parsed "commodities" }
    return $rows
}

function Import-UndermineItems($target, $parsed) {
    $result = Get-JsonProp $parsed "result"
    if ($null -eq $result) { $result = $parsed }
    $items = Get-JsonProp $result "items"
    if ($null -eq $items) { $items = Get-JsonProp $result "commodities" }
    if ($null -eq $items) { return 0 }
    $added = 0
    foreach ($key in @($items.Keys)) {
        $row = $items[$key]
        $qty = Convert-ToInt64 (Get-JsonProp $row "quantity")
        $price = Convert-ToInt64 (Get-JsonProp $row "price")
        if ($null -eq $qty -or $qty -le 0 -or $null -eq $price -or $price -le 0) { continue }
        $id = Convert-ToInt64 (Get-JsonProp $row "item")
        if ($null -eq $id -or $id -le 0) { $id = Convert-ToInt64 $key }
        if ($null -eq $id -or $id -le 0) { continue }
        if (-not $target.ContainsKey($id)) {
            $target[$id] = @{ price = $price; qty = $qty }
            $added++
        }
    }
    return $added
}

function Get-UndermineSnapshotUnix($parsed) {
    $result = Get-JsonProp $parsed "result"
    if ($null -eq $result) { $result = $parsed }
    $stamp = [string](Get-JsonProp $result "snapshot")
    if ([string]::IsNullOrWhiteSpace($stamp)) { $stamp = [string](Get-JsonProp $result "lastUpdated") }
    if ([string]::IsNullOrWhiteSpace($stamp)) { return $null }
    $dto = [DateTimeOffset]::Parse($stamp)
    return [int64]$dto.ToUnixTimeSeconds()
}

function Test-UeRegion([string]$region, [string]$want) {
    if ($want -eq "eu") { return $region -eq "eu" -or $region -eq "euf" }
    return $region -eq "us" -or $region -eq "usf"
}

function Get-UeNames($market) {
    $region = $market.region.ToUpperInvariant()
    $faction = "Alliance"
    if ($market.faction -eq "horde") { $faction = "Horde" }
    $rules = @("PvP")
    if ($market.ruleset -eq "pve") { $rules = @("PvE", "Normal") }
    elseif ($market.ruleset -eq "rp") { $rules = @("RP", "Roleplay") }
    elseif ($market.ruleset -eq "rppvp") { $rules = @("RP PvP", "Roleplay PvP", "RP-PvP") }
    $names = @()
    foreach ($rule in $rules) {
        $names += "$rule $faction $region"
        $names += "$region $rule $faction"
    }
    return $names
}

function Get-UeSlugs($market) {
    $faction = $market.faction
    if ($market.ruleset -eq "pve") { return @("pve-$faction", "normal-$faction") }
    if ($market.ruleset -eq "rp") { return @("rp-$faction", "roleplay-$faction") }
    if ($market.ruleset -eq "rppvp") { return @("rppvp-$faction", "rp-pvp-$faction", "roleplay-pvp-$faction") }
    return @("pvp-$faction")
}

function Test-UeRp([string]$text) {
    if ($text.Contains("roleplay") -or $text.Contains("rppvp") -or $text.Contains("rp-pvp") -or $text.Contains("rp_pvp")) { return $true }
    for ($i = 0; $i -lt ($text.Length - 1); $i++) {
        if ($text[$i] -ne "r" -or $text[$i + 1] -ne "p") { continue }
        $before = $i -eq 0 -or -not [char]::IsLetter($text[$i - 1])
        $after = ($i + 2) -ge $text.Length -or -not [char]::IsLetter($text[$i + 2])
        if ($before -and $after) { return $true }
    }
    return $false
}

function Test-UeTokens([string]$text, $market) {
    if ([string]::IsNullOrWhiteSpace($text)) { return $false }
    $s = $text.ToLowerInvariant()
    if (-not $s.Contains($market.faction)) { return $false }
    $pvp = $s.Contains("pvp")
    $rp = Test-UeRp $s
    $pve = $s.Contains("pve") -or $s.Contains("normal")
    if ($market.ruleset -eq "pvp") { return $pvp -and -not $rp }
    if ($market.ruleset -eq "rppvp") { return $pvp -and $rp }
    if ($market.ruleset -eq "rp") { return $rp -and -not $pvp }
    return $pve -and -not $pvp -and -not $rp
}

function Get-UeScore($market, [string]$region, [string]$name, [string]$slug) {
    if (-not (Test-UeRegion $region $market.region)) { return 0 }
    foreach ($preferred in (Get-UeNames $market)) {
        if ($name -and $name.Trim().Equals($preferred, [StringComparison]::OrdinalIgnoreCase)) { return 100 }
    }
    if ($slug) {
        $slugNorm = $slug.Trim().ToLowerInvariant()
        foreach ($preferred in (Get-UeSlugs $market)) {
            if ($slugNorm -eq $preferred) { return 80 }
        }
        if (Test-UeTokens $slugNorm $market) { return 50 }
    }
    if ($name -and (Test-UeTokens $name.Trim().ToLowerInvariant() $market)) { return 40 }
    return 0
}

function Find-UndermineSlug([string]$apiKey, [string]$cachedSlug, [string]$cachedRegion, [bool]$allowCache, $market) {
    $url = "https://api.undermine.exchange/v1/static/realms.json"
    $resp = Invoke-AhRequest $url $null $apiKey $null
    if ($resp.status -ne 200) {
        if ($allowCache -and $cachedSlug) {
            $region = $cachedRegion
            if ([string]::IsNullOrWhiteSpace($region)) { $region = $market.region }
            Write-Host "Undermine realm list returned $($resp.status). Using saved slug $cachedSlug."
            return @{ slug = $cachedSlug; region = $region }
        }
        throw "Undermine realm list returned $($resp.status)."
    }
    $parsed = (Get-Serializer).DeserializeObject($resp.body)
    $result = Get-JsonProp $parsed "result"
    $realms = Get-JsonProp $result "realms"
    $best = $null
    $bestScore = 0
    if ($realms) {
        foreach ($realm in $realms) {
            $region = [string](Get-JsonProp $realm "region")
            $name = [string](Get-JsonProp $realm "name")
            $slug = [string](Get-JsonProp $realm "slug")
            if (-not $slug -or -not $region) { continue }
            $score = Get-UeScore $market $region $name $slug
            if ($score -gt $bestScore) {
                $bestScore = $score
                $best = @{ slug = $slug; region = $region }
            }
        }
    }
    if ($best) {
        if ($bestScore -lt 100) {
            $names = @(Get-UeNames $market)
            Write-Host "Undermine had no realm named '$($names[0])'. Using slug $($best.slug)."
        }
        return $best
    }
    if ($allowCache -and $cachedSlug) {
        $region = $cachedRegion
        if ([string]::IsNullOrWhiteSpace($region)) { $region = $market.region }
        return @{ slug = $cachedSlug; region = $region }
    }
    throw "Undermine realm list has no realm for $($market.label)."
}

function Import-Undermine([string]$apiKey, [string]$region, [string]$slug) {
    $ue = New-Object "System.Collections.Generic.Dictionary[int64,object]"
    $updated = $null
    $base = "https://api.undermine.exchange/v1/realm/$region/$slug"
    foreach ($path in @("items.json", "commodities.json")) {
        $resp = Invoke-AhRequest ($base + "/" + $path) $null $apiKey $null
        if ($resp.status -eq 404 -and $path -eq "commodities.json") {
            Write-Host "Undermine has no realm commodities file for $slug. Stackables stay on the Blizzard snapshot."
            continue
        }
        if ($resp.status -ne 200) {
            throw "Undermine $path returned $($resp.status)."
        }
        $parsed = (Get-Serializer).DeserializeObject($resp.body)
        $count = Import-UndermineItems $ue $parsed
        $stamp = Get-UndermineSnapshotUnix $parsed
        if ($null -eq $updated -or ($null -ne $stamp -and $stamp -gt $updated)) { $updated = $stamp }
        Write-Host "Undermine $path : $count priced items."
    }
    return @{ items = $ue; updated = $updated; slug = $slug; region = $region }
}

function Read-State([string]$path) {
    $state = Read-JsonFile $path
    if (-not $state) {
        return @{ auctionsLm = $null; commoditiesLm = $null; updatedUnix = [int64]0; ueSlug = $null; ueRegion = $null; market = $null }
    }
    $updated = Convert-ToInt64 (Get-JsonProp $state "updatedUnix")
    if ($null -eq $updated) { $updated = 0 }
    return @{
        auctionsLm    = [string](Get-JsonProp $state "auctionsLm")
        commoditiesLm = [string](Get-JsonProp $state "commoditiesLm")
        updatedUnix   = [int64]$updated
        ueSlug        = [string](Get-JsonProp $state "ueSlug")
        ueRegion      = [string](Get-JsonProp $state "ueRegion")
        market        = [string](Get-JsonProp $state "market")
    }
}

function Write-State([string]$path, $state) {
    $dir = Split-Path -Parent $path
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $obj = @{
        auctionsLm    = $state.auctionsLm
        commoditiesLm = $state.commoditiesLm
        updatedUnix   = $state.updatedUnix
        ueSlug        = $state.ueSlug
        ueRegion      = $state.ueRegion
        market        = $state.market
    }
    $json = ($obj | ConvertTo-Json -Compress)
    $utf8 = New-Object System.Text.UTF8Encoding $false
    [IO.File]::WriteAllText($path, $json, $utf8)
}

function Get-StateUtc($state) {
    $latest = $null
    foreach ($raw in @($state.auctionsLm, $state.commoditiesLm)) {
        if ([string]::IsNullOrWhiteSpace($raw)) { continue }
        $dto = [DateTimeOffset]::Parse($raw)
        $utc = $dto.UtcDateTime
        if ($null -eq $latest -or $utc -gt $latest) { $latest = $utc }
    }
    return $latest
}

function Update-Snapshot($cfg, $secrets, $paths, $state) {
    $market = $cfg.market
    if (-not $market) { throw "Choose an auction house." }
    $sameMarket = $state.market -and ($state.market -eq $market.id)
    if (-not $sameMarket) {
        $state.auctionsLm = $null
        $state.commoditiesLm = $null
        $state.ueSlug = $null
        $state.ueRegion = $null
    }
    $token = Get-BlizzardToken $secrets.clientId $secrets.clientSecret
    $aucUrl = "$($market.apiHost)/data/wow/ruleset/2/auctions/$($market.house)?namespace=$($market.namespace)&locale=en_US"
    $comUrl = "$($market.apiHost)/data/wow/ruleset/2/auctions/$($market.house)/commodities?namespace=$($market.namespace)&locale=en_US"
    $auc = Invoke-AhRequest $aucUrl $token $null $state.auctionsLm
    if ($auc.status -eq 401) {
        $script:Token = $null
        $token = Get-BlizzardToken $secrets.clientId $secrets.clientSecret
        $auc = Invoke-AhRequest $aucUrl $token $null $state.auctionsLm
    }
    $com = Invoke-AhRequest $comUrl $token $null $state.commoditiesLm
    if ($com.status -eq 401) {
        $script:Token = $null
        $token = Get-BlizzardToken $secrets.clientId $secrets.clientSecret
        $com = Invoke-AhRequest $comUrl $token $null $state.commoditiesLm
    }

    $aucOk = $auc.status -eq 200 -or $auc.status -eq 304
    $comOk = $com.status -eq 200 -or $com.status -eq 304
    if (-not $aucOk -or -not $comOk) {
        Write-Host "Blizzard auctions $($auc.status), commodities $($com.status)."
        return "failed"
    }
    $luaRepoEarly = Join-Path $PSScriptRoot "addon\AHnywhere_Data\Prices.lua"
    if ($auc.status -eq 304 -and $com.status -eq 304 -and (Test-Path $luaRepoEarly)) {
        if ($cfg.wowAddonDir -and (Test-Path $cfg.wowAddonDir)) {
            Install-Addons $PSScriptRoot $cfg.wowAddonDir
        }
        Write-Host "Blizzard snapshot unchanged ($($state.auctionsLm))."
        return "unchanged"
    }

    $aucBody = $auc.body
    $comBody = $com.body
    if ($auc.status -eq 304) {
        if (-not (Test-Path $paths.auctionsRaw)) { return "failed" }
        $aucBody = [IO.File]::ReadAllText($paths.auctionsRaw)
    }
    if ($com.status -eq 304) {
        if (-not (Test-Path $paths.commoditiesRaw)) { return "failed" }
        $comBody = [IO.File]::ReadAllText($paths.commoditiesRaw)
    }

    Write-Host "Parsing $($market.label) listings..."
    $map = New-PriceMap
    Import-ListingBody $map $aucBody $false
    Import-ListingBody $map $comBody $true
    $total = 0
    foreach ($rec in $map.Values) { $total += [int]$rec.listings }

    $ueItems = New-Object "System.Collections.Generic.Dictionary[int64,object]"
    $ueUpdated = $null
    $ueSlug = $state.ueSlug
    $ueRegion = $state.ueRegion
    if ($secrets.undermineApiKey) {
        try {
            $cachedSlug = $null
            $cachedRegion = $null
            if ($sameMarket) {
                $cachedSlug = $state.ueSlug
                $cachedRegion = $state.ueRegion
            }
            $found = Find-UndermineSlug $secrets.undermineApiKey $cachedSlug $cachedRegion ([bool]$sameMarket) $market
            $ue = Import-Undermine $secrets.undermineApiKey $found.region $found.slug
            $ueItems = $ue.items
            $ueUpdated = $ue.updated
            $ueSlug = $ue.slug
            $ueRegion = $ue.region
        } catch {
            Write-Host "Undermine skipped: $($_.Exception.Message)"
        }
    } else {
        Write-Host "No undermineApiKey. Blizzard prices only."
    }

    $updated = [int64]0
    foreach ($part in @($auc, $com)) {
        if ($part.lastModifiedUtc) {
            $unix = Convert-ToUnix $part.lastModifiedUtc
            if ($unix -gt $updated) { $updated = $unix }
        }
    }
    if ($updated -le 0) { $updated = Convert-ToUnix ([datetime]::UtcNow) }

    $aucArray = Get-JsonArrayText $aucBody "auctions"
    if ($aucArray -eq "[]") { $aucArray = Get-JsonArrayText $aucBody "commodities" }
    $comArray = Get-JsonArrayText $comBody "auctions"
    if ($comArray -eq "[]") { $comArray = Get-JsonArrayText $comBody "commodities" }
    Write-SnapshotFile $paths.snapshot $updated $aucArray $comArray $market

    $utf8 = New-Object System.Text.UTF8Encoding $false
    if ($auc.status -eq 200) { [IO.File]::WriteAllText($paths.auctionsRaw, $aucBody, $utf8) }
    if ($com.status -eq 200) { [IO.File]::WriteAllText($paths.commoditiesRaw, $comBody, $utf8) }

    $luaRepo = Join-Path $PSScriptRoot "addon\AHnywhere_Data\Prices.lua"
    Write-PricesLua $luaRepo $map $ueItems $updated $ueUpdated $ueSlug $total $market
    if ($cfg.wowAddonDir -and (Test-Path $cfg.wowAddonDir)) {
        Install-Addons $PSScriptRoot $cfg.wowAddonDir
        Write-Host "Installed addons to $($cfg.wowAddonDir)"
    } else {
        Write-Host "wowAddonDir is missing on disk. Prices.lua is in addon\AHnywhere_Data. /reload after you copy AHnywhere and AHnywhere_Data into Interface\AddOns."
    }

    if ($auc.status -eq 200 -and $auc.lastModifiedRaw) { $state.auctionsLm = $auc.lastModifiedRaw }
    if ($com.status -eq 200 -and $com.lastModifiedRaw) { $state.commoditiesLm = $com.lastModifiedRaw }
    $state.updatedUnix = $updated
    $state.market = $market.id
    $state.ueSlug = $ueSlug
    $state.ueRegion = $ueRegion
    Write-State $paths.state $state
    Write-Host "Saved $total listings, $($map.Count) items. Snapshot unix $updated. Type /reload in WoW."
    return "updated"
}

function Invoke-PollWindow($cfg, $secrets, $paths, $state, [datetime]$deadline) {
    while ($true) {
        $result = "failed"
        try {
            $result = Update-Snapshot $cfg $secrets $paths $state
        } catch {
            Write-Host "ERROR $($_.Exception.Message)"
            $result = "failed"
        }
        if ($result -eq "updated" -or $result -eq "unchanged") { return $result }
        $remain = ($deadline - [datetime]::UtcNow).TotalSeconds
        if ($remain -lt 1) { return "failed" }
        $wait = [Math]::Min([double]$cfg.retrySeconds, $remain)
        Write-Host ("Retrying in {0:N0}s ({1:N0}s left in this window)." -f $wait, $remain)
        Start-Sleep -Seconds ([int][Math]::Max(1, $wait))
        $state = Read-State $paths.state
    }
}

function Wait-UntilUtc([datetime]$utc) {
    $shown = $false
    while ($true) {
        $secs = ($utc - [datetime]::UtcNow).TotalSeconds
        if ($secs -le 1) { return }
        if (-not $shown) {
            Write-Host ("Next check {0:yyyy-MM-dd HH:mm:ss} local / {1:HH:mm:ss} UTC." -f $utc.ToLocalTime(), $utc)
            $shown = $true
        }
        $chunk = [int][Math]::Min($secs, 60)
        if ($chunk -lt 1) { $chunk = 1 }
        Start-Sleep -Seconds $chunk
    }
}

function Assert-Same($name, $actual, $expected) {
    $left = if ($null -eq $actual) { "<null>" } else { [string]$actual }
    $right = if ($null -eq $expected) { "<null>" } else { [string]$expected }
    if ($left -ne $right) { throw "$name expected $right but was $left" }
}

function Invoke-SelfTest {
    $map = New-PriceMap
    Add-AhStack $map 2589 200 (45 * 200)
    $row = Get-RowNumbers $map[2589]
    Assert-Same "linen min" $row.min 45
    Assert-Same "linen qty" $row.qty 200
    Assert-Same "linen n" $row.n 1
    Assert-Same "linen med" $row.med 45
    Assert-Same "linen avg" $row.avg 45
    Assert-Same "linen ladder" ($row.ladder -join ",") "45,200"

    $gear = New-PriceMap
    Add-AhStack $gear 1 1 100
    Add-AhStack $gear 1 2 300
    $g = Get-RowNumbers $gear[1]
    Assert-Same "gear min" $g.min 100
    Assert-Same "gear qty" $g.qty 3
    Assert-Same "gear n" $g.n 2
    Assert-Same "gear med" $g.med 150
    Assert-Same "gear avg" $g.avg 133
    Assert-Same "gear ladder" ($g.ladder -join ",") "100,1,150,2"

    $mixed = New-PriceMap
    Add-AhStack $mixed 7 10 (45 * 10)
    Add-AhStack $mixed 7 2 100
    $m = Get-RowNumbers $mixed[7]
    Assert-Same "mixed min" $m.min 45
    Assert-Same "mixed qty" $m.qty 12
    Assert-Same "mixed med" $m.med 45
    Assert-Same "mixed avg" $m.avg 46

    $bids = New-PriceMap
    Add-AhStack $bids 9 4 $null
    $b = Get-RowNumbers $bids[9]
    Assert-Same "bid min" $b.min $null
    Assert-Same "bid qty" $b.qty 4
    Assert-Same "bid n" $b.n 1
    Assert-Same "bid ladder" $b.ladder.Count 0

    $wide = New-PriceMap
    $ladder = New-Object "System.Collections.Generic.Dictionary[int64,int64]"
    for ($i = 1; $i -le 41; $i++) { $ladder[[int64]$i] = [int64]1 }
    $flat = Get-PriceLadder $ladder
    Assert-Same "fold count" $flat.Count 80
    Assert-Same "fold first" $flat[0] 1
    Assert-Same "fold last price" $flat[78] 41
    Assert-Same "fold last qty" $flat[79] 2

    $body = '{"_links":{"self":{"href":"https://example.test/auctions/110"}},"auctions":[{"id":1,"item":{"id":2589,"bonus_lists":[1]},"buyout":4500,"quantity":100,"time_left":"LONG","bid":10}]}'
    $sliced = Get-JsonArrayText $body "auctions"
    if ($sliced.IndexOf("2589") -lt 0) { throw "array slice missed the auction" }
    $parsedMap = New-PriceMap
    Import-ListingBody $parsedMap $body $false
    Assert-Same "json min" (Get-RowNumbers $parsedMap[2589]).min 45

    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("ahnywhere-selftest-" + [guid]::NewGuid().ToString("n"))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        $ue = New-Object "System.Collections.Generic.Dictionary[int64,object]"
        $ue[[int64]2589] = @{ price = [int64]40; qty = [int64]10 }
        $lua = Join-Path $tmp "Prices.lua"
        $sample = Get-ForeverMarket "us-pvp-alliance"
        if ($null -ne (Get-ForeverMarket "")) { throw "empty market should not resolve" }
        if ($null -ne (Get-ForeverMarket "us-pvp-neutral")) { throw "unknown market should not resolve" }
        Assert-Same "eu pve house" (Get-ForeverMarket "eu-pve-alliance").house 111
        Assert-Same "us rp pvp horde" (Get-ForeverMarket "us-rppvp-horde").house 124
        Write-PricesLua $lua $map $ue 1700000000 1700000100 "pvp-alliance" 1 $sample
        $text = [IO.File]::ReadAllText($lua)
        if ($text -notmatch "\[2589\] = \{min=45,qty=200,n=1,med=45,avg=45,ladder=\{ 45,200 \},uePrice=40,ueQty=10\}") {
            throw "Prices.lua row was:`n$text"
        }
        if ($text -notmatch "cj = \[\[;2589:45:200:1:45:45;\]\]") { throw "CJ string missing" }
        if ($text -notmatch 'cjKey = "gm14-Alliance"') { throw "CJ key missing" }
    } finally {
        Remove-Item -Recurse -Force $tmp
    }

    $last = [datetime]::SpecifyKind([datetime]"2026-12-11T03:00:00", [DateTimeKind]::Utc)
    $now = [datetime]::SpecifyKind([datetime]"2026-12-11T03:10:00", [DateTimeKind]::Utc)
    Assert-Same "next hour" (Get-NextPollUtc $last $now 5).ToString("HH:mm") "04:00"
    $now2 = [datetime]::SpecifyKind([datetime]"2026-12-11T04:18:00", [DateTimeKind]::Utc)
    $last2 = [datetime]::SpecifyKind([datetime]"2026-12-11T03:17:00", [DateTimeKind]::Utc)
    Assert-Same "inside window" (Get-NextPollUtc $last2 $now2 5).ToString("HH:mm") "04:17"
    $now3 = [datetime]::SpecifyKind([datetime]"2026-12-11T05:30:00", [DateTimeKind]::Utc)
    Assert-Same "skip missed" (Get-NextPollUtc $last $now3 5).ToString("HH:mm") "06:00"

    Write-Host "Self-test passed."
}

function Get-Paths {
    $data = Join-Path $PSScriptRoot "data"
    return @{
        data            = $data
        state           = Join-Path $data "state.json"
        snapshot        = Join-Path $data "snapshot.json"
        auctionsRaw     = Join-Path $data "auctions.json"
        commoditiesRaw  = Join-Path $data "commodities.json"
    }
}

if ($SelfTest) {
    Invoke-SelfTest
    return
}

$cfg = Get-AppConfig
$secrets = Get-Secrets
$paths = Get-Paths
New-Item -ItemType Directory -Force -Path $paths.data | Out-Null
$state = Read-State $paths.state

Write-Host "AHnywhere updater: $($cfg.market.label) (house $($cfg.market.house))."
if (-not (Test-Path $cfg.wowAddonDir)) {
    Write-Host "Addon folder not found yet: $($cfg.wowAddonDir)"
}

$deadline = [datetime]::UtcNow.AddMinutes($cfg.retryMinutes)
$result = Invoke-PollWindow $cfg $secrets $paths $state $deadline
if ($Once) {
    if ($result -eq "failed") { exit 1 }
    exit 0
}

while ($true) {
    $state = Read-State $paths.state
    $last = Get-StateUtc $state
    if ($null -eq $last) {
        Write-Host "No snapshot yet. Trying again in 60s."
        Start-Sleep -Seconds 60
        $deadline = [datetime]::UtcNow.AddMinutes($cfg.retryMinutes)
        Invoke-PollWindow $cfg $secrets $paths $state $deadline | Out-Null
        continue
    }
    $next = Get-NextPollUtc $last ([datetime]::UtcNow) $cfg.retryMinutes
    if ($next -gt [datetime]::UtcNow.AddSeconds(2)) {
        Wait-UntilUtc $next
    }
    $deadline = $next.AddMinutes($cfg.retryMinutes)
    if ($deadline -lt [datetime]::UtcNow) {
        $deadline = [datetime]::UtcNow.AddMinutes($cfg.retryMinutes)
    }
    Invoke-PollWindow $cfg $secrets $paths $state $deadline | Out-Null
}
