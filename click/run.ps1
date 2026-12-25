param([string]$Server, [string]$Real, [string]$Out)
$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force $Out | Out-Null
Add-Type -AssemblyName System.Drawing, System.Windows.Forms

function Shot([string]$Name) {
    try {
        $area = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
        $image = New-Object System.Drawing.Bitmap $area.Width, $area.Height
        [System.Drawing.Graphics]::FromImage($image).CopyFromScreen(0, 0, 0, 0, $image.Size)
        $image.Save("$Out\$Name.png")
    } catch { "shot $Name failed: $_" }
}

function Act([string]$Step, [string]$Title, [string]$Text) {
    $more = if ($Text) { @('-Text', $Text) } else { @() }
    $said = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\notifications.ps1" -Step $Step -Title $Title @more 2>&1 | Out-String
    "ui $Step exit $LASTEXITCODE $($said.Trim())"
}

function Scenario([string]$Name, [string]$Mode, [string]$Step, [bool]$Running) {
    "`n=== $Name (mode $Mode, step $Step, program running: $Running)"
    $app = "org.telegram.probe.$Name"; $title = "Probe $Name"; $log = "$Out\$Name.server.log"; $id = "{$([guid]::NewGuid().ToString().ToUpper())}"; $scheme = "probe-$Name"
    $key = "HKCU:\Software\Classes\AppUserModelId\$app"
    New-Item -Force $key | Out-Null
    if ($Mode -in 'stub', 'full', 'machine') { Set-ItemProperty $key CustomActivator $id }
    if ($Mode -in 'full', 'machine') {
        $place = if ($Mode -eq 'full') { 'HKCU' } else { 'HKLM' }
        New-Item -Force "${place}:\Software\Classes\CLSID\$id\LocalServer32" | Out-Null
        Set-Item "${place}:\Software\Classes\CLSID\$id\LocalServer32" "`"$Server`" `"$log`" $id --"
    }
    $kind = ''; $launch = 'group.1.open'
    if ($Mode -eq 'protocol') {
        New-Item -Force "HKCU:\Software\Classes\$scheme\shell\open\command" | Out-Null
        Set-ItemProperty "HKCU:\Software\Classes\$scheme" 'URL Protocol' ''
        Set-Item "HKCU:\Software\Classes\$scheme\shell\open\command" "`"$Server`" `"$log`" $id -- `"%1`""
        $kind = ' activationType="protocol"'; $launch = "${scheme}:group.1.open"
    }
    $xml = "<toast$kind launch=`"$launch`"><visual><binding template=`"ToastGeneric`"><text>$title</text><text>Hello</text></binding></visual><actions><input id=`"text`" type=`"text`" placeHolderContent=`"Reply`"/><action content=`"Send`" arguments=`"group.1.reply`" activationType=`"background`" hint-inputId=`"text`"/></actions><audio silent=`"true`"/></toast>"
    $stay = if ($Running) { 60 } else { 12 }
    $file = "$Out\$Name.program.log"
    $quoted = $xml.Replace('"', '\"')
    $program = Start-Process $Real -ArgumentList "post $app `"$quoted`" $stay" -RedirectStandardOutput $file -RedirectStandardError "$file.err" -PassThru -WindowStyle Hidden
    Start-Sleep 3
    Shot "$Name-popup"
    if (-not $Running) { $program.WaitForExit(); Start-Sleep 2 } else { Start-Sleep 9 }
    "registry"; reg.exe query "HKCU\Software\Classes\AppUserModelId\$app" /s
    "history, program running: $Running"; & $Real list $app
    Act 'center-shown' $title
    Shot "$Name-center"
    Act "center-$Step" $title 'typed text'
    Start-Sleep 1
    Shot "$Name-after"
    Start-Sleep 6
    if (-not (Test-Path $log)) { Start-Sleep 10 }
    "history after the answer"; & $Real list $app
    'server log'; if (Test-Path $log) { Get-Content $log } else { 'no program was started' }
    if ($Running) { Stop-Process -Id $program.Id -Force -ErrorAction SilentlyContinue }
    Start-Sleep 1
    'program log'; Get-Content $file | Group-Object | ForEach-Object { "$($_.Count) x $($_.Name)" }; Get-Content "$file.err"
    & $Real clear $app
}

function SecondStart {
    "`n=== a second start while the first program runs"
    $app = 'org.telegram.probe.second'
    $xml = '<toast launch=\"group.1.open\"><visual><binding template=\"ToastGeneric\"><text>Probe second</text></binding></visual></toast>'
    $file = "$Out\second.program.log"
    $program = Start-Process $Real -ArgumentList "post $app `"$xml`" 20" -RedirectStandardOutput $file -PassThru -WindowStyle Hidden
    Start-Sleep 8
    'before'; & $Real list $app
    'the second program connects and clears, as WindowsNotificationCenter does in its init'; & $Real clear $app
    Start-Sleep 1
    'after, the first program still runs: ' + (-not $program.HasExited); & $Real list $app
    Stop-Process -Id $program.Id -Force -ErrorAction SilentlyContinue
}

[System.Environment]::OSVersion.VersionString
whoami.exe /groups | Select-String 'Label' | Out-String
Get-Process explorer, ShellExperienceHost -ErrorAction SilentlyContinue | Select-Object Name, Id, SessionId | Format-Table | Out-String
Scenario 'today' 'none' 'click' $false
Scenario 'todayrunning' 'none' 'click' $true
Scenario 'stub' 'stub' 'click' $false
Scenario 'fullclick' 'full' 'click' $false
Scenario 'fullreply' 'full' 'reply' $false
Scenario 'machineclick' 'machine' 'click' $false
Scenario 'machinereply' 'machine' 'reply' $false
Scenario 'fullrunning' 'full' 'click' $true
Scenario 'protocol' 'protocol' 'click' $false
Scenario 'protocolrunning' 'protocol' 'click' $true
SecondStart
exit 0
