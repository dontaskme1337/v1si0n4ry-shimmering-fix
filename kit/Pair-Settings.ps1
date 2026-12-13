# Use the existing Pair shader files with fixed launch settings.
[CmdletBinding()]
param(
    [ValidateSet('Split','Full','Control')][string]$Mode = 'Full',
    [ValidateSet('Off','DLSS','RR')][string]$Upscaler = 'RR',
    [ValidateSet('Medium','Ultra')][string]$GI = 'Medium',
    [string]$LarpRoot = 'G:\CNF\larp-v1.1.12-windows-nvidia-FULL\Larp',
    [string]$WorkRoot = 'G:\LARP124-RR-WithSaves',
    [string]$ProbeRoot = 'G:\LARP124-RR-ShadowProbe',
    [string]$CacheRoot,
    [string]$DlssDir,
    [string]$GameDir,
    [string]$BaselineSource = 'G:\LARP-1.2.4-RR-DXR\LARP-1.2.4-RR-DXR',
    [string]$TraceSource,
    [switch]$CheckOnly
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2
$Mode = switch ($Mode) { 'Full' { 'Full' } 'Control' { 'Control' } default { 'Split' } }
$Upscaler = $Upscaler.ToUpperInvariant()
$GI = $GI.ToLowerInvariant()
$selection = @{OFF='off';DLSS='dlss';RR='dlss-rr'}[$Upscaler]
function Test-ReflectionFolder([string]$p) { return (Test-Path -LiteralPath $p -PathType Container) }
function Test-ReflectionFile([string]$p) { return (Test-Path -LiteralPath $p -PathType Leaf) }
function Get-ReflectionFullPath([string]$p) { return [IO.Path]::GetFullPath($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($p)) }
function Test-ReflectionPathUnder([string]$p, [string]$root) {
    $sep = [IO.Path]::DirectorySeparatorChar
    $path = (Get-ReflectionFullPath $p).TrimEnd($sep) + $sep
    $base = (Get-ReflectionFullPath $root).TrimEnd($sep) + $sep
    return $path.StartsWith($base, [StringComparison]::OrdinalIgnoreCase)
}
function New-ReflectionDirectory([string]$p) { [void][IO.Directory]::CreateDirectory($p) }
function Copy-ReflectionTree([string]$from, [string]$to) {
    if ((Get-Item -LiteralPath $from -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "Save folder contains a link. Copy a regular save folder into the test profile manually. Path $from"
    }
    New-ReflectionDirectory $to
    foreach ($item in (Get-ChildItem -LiteralPath $from -Force)) {
        $dest = Join-Path $to $item.Name
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Linked save entry skipped. Check $($item.FullName)" }
        if ($item.PSIsContainer) { Copy-ReflectionTree $item.FullName $dest }
        else { [IO.File]::Copy($item.FullName, $dest, $false) }
    }
}
function Find-ReflectionModels([string[]]$paths) {
    $first = $null
    foreach ($dir in $paths) {
        if ([string]::IsNullOrWhiteSpace($dir)) { continue }
        if (!(Test-ReflectionFile (Join-Path $dir 'nvngx_dlss.dll'))) { continue }
        if (!$first) { $first = $dir }
        if (Test-ReflectionFile (Join-Path $dir 'nvngx_dlssd.dll')) { return $dir }
    }
    return $first
}
function Read-ReflectionOptions([string]$ini) {
    $vals = @{ frame_rate = '60'; stream_budget = 'default' }
    if (Test-ReflectionFile $ini) {
        foreach ($line in (Get-Content -LiteralPath $ini)) {
            $t = ($line -replace '[;#].*$', '').Trim()
            if ($t -match '^(frame_rate|stream_budget)\s*=\s*(.+)$') {
                $vals[$Matches[1]] = $Matches[2].Trim().ToLowerInvariant()
            }
        }
    }
    if ($vals.frame_rate -notin '30','40','60') { throw "Unexpected frame_rate in $ini" }
    if ($vals.stream_budget -notmatch '^(default|[1-9][0-9]{0,6})$') { throw "Unexpected stream_budget in $ini" }
    return $vals
}
function Find-ReflectionCache([string]$profile, [string]$given) {
    if ($given) {
        $path = Get-ReflectionFullPath $given
        if (!(Test-ReflectionFolder (Join-Path $path 'pipelines'))) { throw "Missing pipelines directory in $path. Pass the cache folder containing pipelines." }
        return $path
    }
    $candidates = @((Join-Path $profile 'cache'),(Join-Path (Split-Path -Parent $profile) 'LARP124-RR-Test/cache')) | Select-Object -Unique
    $existing = @($candidates | Where-Object { Test-ReflectionFolder (Join-Path $_ 'pipelines') })
    if ($existing.Count -eq 1) { return $existing[0] }
    if ($existing.Count -eq 0) { throw 'No existing RR pipeline cache found. Pass -CacheRoot with the full cache folder to keep using your existing pipelines.' }
    # Match only known roots. Do not follow arbitrary paths from the log.
    $logRoot = Join-Path $profile 'logs'
    if (Test-ReflectionFolder $logRoot) {
        $recent = Get-ChildItem -LiteralPath $logRoot -Filter 'play*.log' -File | Sort-Object LastWriteTime -Descending | Select-Object -First 4
        foreach ($file in $recent) {
            $line = Get-Content -LiteralPath $file.FullName -TotalCount 500 | Where-Object { $_ -match 'LARP_PIPELINE_CACHE_DIR|pipelines\s+kept in' } | Select-Object -First 1
            if ($line) {
                foreach ($c in $existing) {
                    if ($line.Replace('/','\').IndexOf((Join-Path $c 'pipelines').Replace('/','\'),[StringComparison]::OrdinalIgnoreCase) -ge 0) { return $c }
                }
            }
        }
    }
    Write-Host 'Both caches exist and no recent log identifies one. Using the cache under the supplied RR work folder. Pass -CacheRoot to select another.'
    return $existing[0]
}

# Build an isolated, reusable replacement set. LARP reads exactly these four directories.
function Get-ReflectionOverlay([string]$Source, [string]$Store, [string]$Mode, [switch]$VerifyOnly) {
    $assets = Join-Path $PSScriptRoot 'pair-shaders'
    if (!(Test-ReflectionFile (Join-Path $assets 'files.csv'))) { throw 'Place Pair-Settings.cmd and Pair-Settings.ps1 beside Test-Pair.cmd with its existing pair-shaders folder.' }
    $rows = @(Import-Csv -LiteralPath (Join-Path $assets 'files.csv') | Where-Object { $_.Mode -eq $Mode })
    $programs = @('34fb51b8a0312e82','71883e40620a567a')
    if ($rows.Count -ne 4) {throw "The $Mode shader set needs four files. Extract the complete package."}
    $expected = @{}
    foreach ($program in $programs) {
        $heaps = @($rows | Where-Object { $_.Program -ceq $program } | ForEach-Object { $_.Heap } | Sort-Object)
        if (($heaps -join ',') -ne '1000000,2097152') {
            throw "Check files.csv. Program $program must have both heap sizes for $Mode."
        }
        $expected[$program] = @{}
    }
    $subdirs = @('', 'heap-2097152', 'nvidia-od', 'nvidia-od/heap-2097152')
    $sources = @{}
    foreach ($sub in $subdirs) {
        $at = if ($sub) { Join-Path $Source $sub } else { $Source }
        if (!(Test-Path -LiteralPath $at -PathType Container)) { continue }
        foreach ($file in Get-ChildItem -LiteralPath $at -File -Force) {
            # Keep unrelated replacements, including the glass fix.
            if ($file.Name -match '^(34fb51b8a0312e82|71883e40620a567a)\.compute\.(?:views|interface|dxil)$') { continue }
            $name = if ($sub) { "$sub/$($file.Name)" } else { $file.Name }
            $sources[$name] = $file.FullName
        }
    }

    foreach ($row in $rows) {
        $target = "$($row.Program).compute"
        $name = if ($row.Heap -eq '1000000') { "$target.dxil" } else { "heap-2097152/$target.dxil" }
        $file = Join-Path (Join-Path $assets $Mode.ToLowerInvariant()) $name
        if ($row.LoaderHash -notmatch '^[0-9a-f]{16}$' -or (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $row.SHA256) {
            throw "Integrity check failed for $file. Extract the complete package again."
        }
        $sources[$name] = $file
        if ($expected[$row.Program].ContainsKey($row.LoaderHash)) {throw "Duplicate loader ID for $target."}
        $expected[$row.Program][$row.LoaderHash] = $row.Heap
    }

    [string[]]$names = $sources.Keys
    [array]::Sort($names,[StringComparer]::Ordinal)
    $manifest = @(foreach ($name in $names) {
        "$name $((Get-FileHash -LiteralPath $sources[$name] -Algorithm SHA256).Hash)"
    }) -join "`n"
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $identity = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($manifest))).Replace('-','').Substring(0,20) }
    finally { $sha.Dispose() }

    $dest = Join-Path $Store ($Mode.ToLowerInvariant()+'-'+$identity)
    $plan = [pscustomobject]@{Path=$dest; Expected=$expected; Programs=$programs}
    if ($VerifyOnly) { return $plan }
    if (!(Test-Path -LiteralPath $dest -PathType Container)) {
        $tmp = Join-Path $Store ('building-'+[Guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($tmp)
        try {
            foreach ($name in $names) {
                $out = Join-Path $tmp $name
                [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($out))
                [IO.File]::Copy($sources[$name],$out,$false)
            }
            try { [IO.Directory]::Move($tmp,$dest) }
            catch { if (!(Test-Path -LiteralPath $dest -PathType Container)) { throw } }
        } finally { if ([IO.Directory]::Exists($tmp)) { [IO.Directory]::Delete($tmp,$true) } }
    }

    # Reject partial, stale or manually modified folders, including extra overrides.
    foreach ($sub in $subdirs) {
        $at = if ($sub) { Join-Path $dest $sub } else { $dest }
        if (!(Test-Path -LiteralPath $at -PathType Container)) { continue }
        foreach ($file in Get-ChildItem -LiteralPath $at -File -Force) {
            $name = if ($sub) { "$sub/$($file.Name)" } else { $file.Name }
            if (!$sources.ContainsKey($name)) { throw "Unexpected staged file $($file.FullName). Move the staged folder $dest aside and retry." }
        }
    }
    $verified = @(foreach ($name in $names) {
        "$name $((Get-FileHash -LiteralPath (Join-Path $dest $name) -Algorithm SHA256).Hash)"
    }) -join "`n"
    if ($verified -cne $manifest) { throw "The staged files differ from their inputs. Move the staged folder $dest aside and retry." }
    return $plan
}

function Read-PairResult([string]$LogFile,$Overlay,$Fixed,[string]$Mode,[int]$ExitCode) {
    $programPattern='(' + ($Overlay.Programs -join '|') + ')'
    $find="options set:|first settings apply|settings\s+menu:|given at once to the title|$programPattern|FidelityFX context|DLSS: feature made|Ray Reconstruction (active|fallback|feature creation failed|unavailable)|DLSS: a call failed|choice taken at the title's frame reset"
    $hashes=@{}
    foreach ($program in $Overlay.Programs) { $hashes[$program] = @{} }
    $events=@()
    $options=''
    $applied=''
    $issues=@()
    $menu=$false
    $context=$false
    $want=$Fixed['upscaler']
    $choice=@{'off'="the title's own";'dlss'='DLSS';'dlss-rr'='DLSS Ray Reconstruction'}[$want]
    $rrActive=$false
    $made=$false
    $wrongFeature=$false
    $wrongSize=$false
    $failed=$false
    $wrongChoice=$false
    $refused=$false
    foreach ($path in @($LogFile,"$LogFile.err")) {
        $leaf=Split-Path -Leaf $path
        if (!(Test-ReflectionFile $path)) {$issues+="Missing $leaf";continue}
        $events+="--- $leaf ---"
        $n=0
        foreach ($hit in Select-String -LiteralPath $path -Pattern $find) {
            $line=($hit.Line -replace '\x1b\[[0-9;]*m','').Trim()
            if ($line -match $programPattern) {
                if ($line -match '\bshader replaced\b' -and
                    $line -match '\bstage="?compute"?(?:\s|$)' -and
                    $line -match ('\bhash="?' + $programPattern + '"?(?:\s|$)')) {
                    $program=$Matches[1]
                    if ($line -match '\bblake3="?([0-9a-f]{16})"?(?:\s|$)') { $hashes[$program][$Matches[1]]=$true }
                    else { $issues+="Missing loader digest for $program" }
                }
                elseif ($line -match 'shader replacement (refused|skipped)') { $refused=$true }
                else {continue}
            }
            if ($line -match 'options set:' -and !$options) { $options=$line }
            if ($line -match 'first settings apply' -and !$applied) { $applied=$line }
            if ($line -match "settings\s+menu:|given at once to the title") { $menu=$true }
            if ($line -match "choice taken at the title's frame reset|the title made its FidelityFX context") {
                if ($line -match '\bupscaler="([^"]+)"' -and $Matches[1] -ne $choice) { $wrongChoice=$true }
            }
            if ($line -match 'DLSS: feature made') {
                if ($line -notmatch '\brender=1968x1104\b' -or $line -notmatch '\boutput=2560x1440\b') { $wrongSize=$true }
                if (($want -eq 'dlss-rr' -and $line -match '\bray_reconstruction=true\b') -or
                    ($want -eq 'dlss' -and $line -match '\bray_reconstruction=false\b')) {
                    $made=$true
                } else { $wrongFeature=$true }
            }
            if ($line -match 'Ray Reconstruction active \(NGX evaluation succeeded\)') { $rrActive=$true }
            if ($line -match 'DLSS: a call failed|DLSS Ray Reconstruction (fallback|feature creation failed|unavailable\. Using)') { $failed=$true }
            if ($line -match 'the title made its FidelityFX context|DLSS: feature made|Ray Reconstruction active') { $context=$true }
            $line=$line -replace '(?i)[a-z]:[\\/][^\r\n]*?settings\.ini','settings.ini'
            $line=$line -replace '(?i)file=.+?\s+size=', 'size='
            if ($n -lt 40) { $events+="$($hit.LineNumber)  "+$line.Substring(0,[Math]::Min(2000,$line.Length)) }
            $n++
        }
        if ($n -gt 40) { $events+="Showing 40 of $n selected lines. All were checked." }
    }
    foreach ($key in $Fixed.Keys) {
        $criterion='(?:\s|,)'+[regex]::Escape($key+'='+$Fixed[$key])+'(?=,|;|\s*$)'
        if ($options -notmatch $criterion) { $issues+="Missing startup confirmation for $key" }
    }
    foreach ($key in @('global_illumination_quality','taa','motion_blur','resolution')) {
        $criterion='(?:\s|,)'+[regex]::Escape($key+' '+$Fixed[$key])+'(?=,|;|\s|$)'
        if ($applied -notmatch $criterion) { $issues+="Unverified in game for $key" }
    }
    if ($want -eq 'off') {
        if ($context) { $issues+='An external upscaler was active' }
    } else {
        if (!$made) { $issues+="Missing feature creation for $choice" }
        if ($wrongFeature -or ($want -eq 'dlss' -and $rrActive)) { $issues+='An unexpected DLSS feature was created' }
        if ($wrongSize) { $issues+='DLSS dimensions differed from 1968x1104 to 2560x1440' }
        if ($want -eq 'dlss-rr' -and !$rrActive) { $issues+='Missing RR evaluation confirmation' }
        if ($failed) { $issues+='Upscaler failure or fallback was reported' }
    }
    if ($menu -or $wrongChoice) { $issues+='A settings or upscaler change was recorded' }
    if ($ExitCode -ne 0) { $issues+="Game exited with code $ExitCode" }
    $loads=@()
    $heaps=@()
    if ($refused) { $issues+='A requested shader was refused or skipped' }
    foreach ($program in $Overlay.Programs) {
        $seen=@($hashes[$program].Keys)
        $expected=$Overlay.Expected[$program]
        if ($seen.Count -eq 1 -and $expected.ContainsKey($seen[0])) {
            $heap=$expected[$seen[0]]
            $heaps+=$heap
            $loads+="$program = $($seen[0]) on heap $heap"
        } else {
            $observed=if ($seen.Count) {$seen -join ', '} else {'none'}
            $loads+="$program expected $($expected.Keys -join ' or '), observed $observed"
            $issues+="Unverified shader $program"
        }
    }
    if ($heaps.Count -eq 2 -and $heaps[0] -ne $heaps[1]) { $issues+='Shader heap sizes differ' }
    $shader=if (!$refused -and $heaps.Count -eq 2 -and $heaps[0] -eq $heaps[1]) {
        "Confirmed both $Mode shader loads. "+($loads -join '. ')+'.'
    } else {
        "Inconclusive $Mode shader pair. "+($loads -join '. ')+'.'
    }
    $outcome=if ($issues.Count) { 'Inconclusive comparison. '+($issues -join '. ')+'.' }
        else { "Confirmed $Mode with GI $($Fixed['global_illumination_quality']) and $choice. Judge shimmer and motion visually." }
    return [pscustomobject]@{Confirmed=($issues.Count -eq 0);Shader=$shader;Outcome=$outcome;Events=$events}
}

if (!$TraceSource) { $TraceSource=$PSScriptRoot }
$src=Get-ReflectionFullPath $TraceSource
$WorkRoot = Get-ReflectionFullPath $WorkRoot
$ProbeRoot = Get-ReflectionFullPath $ProbeRoot
$LarpRoot = Get-ReflectionFullPath $LarpRoot
foreach ($protected in @($src,$WorkRoot,$LarpRoot)) {
    if ((Test-ReflectionPathUnder $ProbeRoot $protected) -or (Test-ReflectionPathUnder $protected $ProbeRoot)) { throw 'Use an isolated -ProbeRoot outside the RR profile, source and working LARP folders.' }
}
$refRoot=Get-ReflectionFullPath $BaselineSource
$refBin=Join-Path $refRoot 'target/release'
$bin = Join-Path $src 'target/diag'
$exe = Join-Path $bin 'larp.exe'
$shaders = Join-Path $src 'target/shader-replace'
$refShaders = Join-Path $refRoot 'target/shader-replace'
if ((Test-ReflectionFolder $refShaders) -and (Get-ChildItem -LiteralPath $refShaders -File -Filter '*.dxil' | Select-Object -First 1)) { $shaders=$refShaders }

if (!(Test-ReflectionFile $exe)) { throw "Cannot find $exe. Put these scripts beside Test-Reflection-Fix.cmd or pass -TraceSource with the folder containing target\diag\larp.exe." }
$origin=Join-Path $ProbeRoot 'data/7952987A'
$ini=Join-Path $origin 'settings.ini'
if (!(Test-ReflectionFile $ini)) { throw "Missing probe settings at $ini. Pass -ProbeRoot with the test profile used for the grid runs." }
if ((Get-Item -Force -LiteralPath $ini).Attributes -band [IO.FileAttributes]::ReparsePoint) {throw 'Use a profile with an ordinary settings.ini file.'}
$profileDirs=@('saves','storage') | Where-Object {Test-ReflectionFolder (Join-Path $origin $_)}
if (!$profileDirs) {throw "Missing probe saves or storage at $origin"}
$before=[IO.File]::ReadAllText($ini)
if ($before.Contains([char]0) -or $before.Contains([char]0xfffd)) {throw 'Cannot read this settings.ini as text.'}
$fixed=[ordered]@{
    resolution='2560x1440'; upscaler=$selection; upscaler_mode='ultra quality'
    upscaler_sharpening='off'; frame_generation='off'; motion_blur='off'
    taa='0'; global_illumination_quality=$GI
}
$after=$before
foreach ($key in $fixed.Keys) {
    $pattern='(?im)^([ \t]*'+[regex]::Escape($key)+'[ \t]*=[ \t]*)[^;#\r\n]*'
    if ([regex]::IsMatch($after,$pattern)) {
        $after=[regex]::Replace($after,$pattern,('${1}'+$fixed[$key]+' '))
    } else {
        # LARP resolves each key independently of its section.
        $after+="`r`n"+$key+' = '+$fixed[$key]+"`r`n"
    }
}
$makeSetting=@(foreach($key in $fixed.Keys) { "$key=$($fixed[$key])" }) -join ', '
$cache = Find-ReflectionCache $WorkRoot $CacheRoot
if ((Test-ReflectionPathUnder $cache $ProbeRoot) -or (Test-ReflectionPathUnder $ProbeRoot $cache) -or (Test-ReflectionPathUnder $cache $src)) { throw 'Use your existing, separate RR cache.' }
$oldBin = Join-Path $LarpRoot 'bin'
if (!(Test-ReflectionFolder $oldBin)) { throw "Cannot find $oldBin. Pass -LarpRoot with the folder that contains series-x.cmd." }
if (!$GameDir) {
    $gf = Join-Path $LarpRoot 'game-dir.txt'
    if (!(Test-ReflectionFile $gf)) { throw 'Missing game-dir.txt. Specify -GameDir or correct -LarpRoot.' }
    $GameDir = (Get-Content -LiteralPath $gf -TotalCount 1).Trim().Trim('"')
}
$game = Join-Path (Get-ReflectionFullPath $GameDir) 'game_scarlett_master.exe'
if (!(Test-ReflectionFile $game)) { throw "Game executable missing at $game" }
$opt = Read-ReflectionOptions (Join-Path $LarpRoot 'options.ini')
if ($DlssDir) {
    $models = Get-ReflectionFullPath $DlssDir
    if (!(Test-ReflectionFolder $models)) { throw "Missing model folder $models" }
} else {
    $models = Find-ReflectionModels @((Join-Path $refBin 'dlss'), $env:LARP_DLSS_PATH, (Join-Path $oldBin 'dlss'), $refBin, $oldBin, (Join-Path $bin 'dlss'), $bin)
}
if ($models) { Write-Host "DLSS model folder $models" }

if (!(Test-ReflectionFile (Join-Path $bin 'D3D12/D3D12Core.dll'))) {throw "Missing D3D12 runtime under $bin. Use the already working Reflection Pass Trace directory."}
$stamp=(Get-Date -Format 'yyyyMMdd-HHmmss-fff')+'-'+[guid]::NewGuid().ToString('N').Substring(0,6)
$tag="preset-$Mode-$GI-$Upscaler-$stamp"
$store=Join-Path $ProbeRoot 'pair-checks'
$run=Join-Path $store $tag
$data=Join-Path $run 'data'
$dest=Join-Path $data '7952987A'
$log=Join-Path $run 'play.log'
$report=Join-Path $store ($tag+'.txt')
$utf8=New-Object System.Text.UTF8Encoding($false)
$sourceHash=(Get-FileHash -LiteralPath $ini -Algorithm SHA256).Hash
Write-Host "GI $GI, $Mode, $Upscaler. $makeSetting"
Write-Host "Series X, cap $($opt.frame_rate), stream budget $($opt.stream_budget)."
Write-Host "The shader and pipeline cache is in $cache"
if (!(Test-ReflectionFolder $shaders) -or !(Get-ChildItem -LiteralPath $shaders -Filter '*.dxil' -File | Select-Object -First 1)) {
    throw "Shader replacements missing in $shaders"
}
$overlay = Get-ReflectionOverlay -Source $shaders -Store (Join-Path $ProbeRoot 'shader-tests/pair') -Mode $Mode -VerifyOnly:$CheckOnly
Write-Host "Reflection mode $Mode. Compute programs $($overlay.Programs -join ', ')."
if ($Mode -eq 'Split') { Write-Host 'Split uses original on left and test on right.' }
if ($CheckOnly) {
    Write-Host "Paths and both $Mode shaders verified at both heap sizes."
    return
}

if (Test-Path -LiteralPath $run) {throw "Run folder exists. $run"}
New-ReflectionDirectory $dest
foreach ($part in $profileDirs) {Copy-ReflectionTree (Join-Path $origin $part) (Join-Path $dest $part)}
[IO.File]::WriteAllText((Join-Path $dest 'settings.ini'),$after,$utf8)
Write-Host "Using a fresh copy of the probe profile under $dest"
Write-Host 'Keep F10 closed. No F8 or F11 is needed. Exit normally to get the report.'
$argv = @('run', ('"' + $game + '"'), '--execute')
if ($opt.stream_budget -ne 'default') { $argv += @('--stream-budget',$opt.stream_budget) }
$argv += @('--','-skipToIIS')
$was = @(Get-ChildItem -Path 'Env:LARP_*')
try {
    foreach ($e in $was) { Remove-Item -LiteralPath ('Env:' + $e.Name) }
    $env:LARP_CACHE_DIR = $cache
    $env:LARP_PIPELINE_CACHE_DIR = Join-Path $cache 'pipelines'
    # Each shader set gives LARP a different manifest identity. Keep the existing
    # warm-manifest-v1.bin for the normal launcher. Both test modes still use blobs.
    $env:LARP_WARM_MANIFEST = 'off'
    Write-Host 'Using the existing pipeline blobs. The normal warm manifest stays untouched.'
    $env:LARP_DATA_DIR = $data
    $env:LARP_FRAME_RATE = $opt.frame_rate
    $env:LARP_SHADER_REPLACE = $overlay.Path
    if ($models) { $env:LARP_DLSS_PATH = $models }
    $env:LARP_FSR_PATH = Join-Path $oldBin 'fsr'
    $env:LARP_DS_TRIGGERS = '1'
    $env:LARP_PROMPTS = 'auto'
    $env:LARP_TRAINER = '1'
    $env:LARP_LOG = 'info,larp_gpu::pix=warn'
    Write-Host "Active shader set $($overlay.Path)"
    Write-Host "Logging to $log"
    $gameProcess = Start-Process -FilePath $exe -ArgumentList $argv -WorkingDirectory $run -NoNewWindow -PassThru -RedirectStandardOutput $log -RedirectStandardError "$log.err"
    $null = $gameProcess.Handle
    $gameProcess.WaitForExit()
    $code = $gameProcess.ExitCode

    Write-Host "Game exit code $code"
} finally {
    Get-ChildItem -Path 'Env:LARP_*' | ForEach-Object { Remove-Item -LiteralPath ('Env:' + $_.Name) }
    foreach ($e in $was) { Set-Item -LiteralPath ('Env:' + $e.Name) -Value $e.Value }
}
$result=Read-PairResult $log $overlay $fixed $Mode $code
$summary=@("GI $GI | $Upscaler | $Mode | $stamp", "Compute programs $($overlay.Programs -join ', ')", "Requested $makeSetting",
    "Source settings SHA256 $sourceHash", "Frame cap $($opt.frame_rate), stream budget $($opt.stream_budget)", "Game exit $code",
    $result.Shader, $result.Outcome, 'Lines below are numbered separately in each log stream.') + $result.Events
[IO.File]::WriteAllLines($report,[string[]]$summary,$utf8)
Write-Host $result.Shader
Write-Host $result.Outcome
Write-Host "Report saved to $report"
if (!$result.Confirmed -and $code -eq 0) { $code=2 }
exit $code
