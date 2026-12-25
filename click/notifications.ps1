param([Parameter(Mandatory)][string]$Step, [Parameter(Mandatory)][string]$Title, [string]$Text)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
Add-Type -Namespace Loom -Name Shell -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string type, string title);
[DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr window, int attribute, out int value, int size);
[DllImport("user32.dll")] public static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
public static bool Hidden(IntPtr window) { int cloaked; DwmGetWindowAttribute(window, 14, out cloaked, 4); return cloaked != 0; }
public static System.Collections.Generic.List<IntPtr> Windows(string type) {
    var found = new System.Collections.Generic.List<IntPtr>();
    var window = IntPtr.Zero;
    while ((window = FindWindowEx(IntPtr.Zero, window, type, null)) != IntPtr.Zero) found.Add(window);
    return found;
}
'@
$element = [System.Windows.Automation.AutomationElement]
$invoke = [System.Windows.Automation.InvokePattern]::Pattern
$parents = [System.Windows.Automation.TreeWalker]::ControlViewWalker

function Wait-For([scriptblock]$Find, [string]$What) {
    for ($try = 0; $try -lt 100; $try++) {
        try { $found = & $Find } catch [System.Windows.Automation.ElementNotAvailableException] { $found = $null }
        if ($found) { return $found }
        Start-Sleep -Milliseconds 50
    }
    throw "timed out: $What"
}

function Find-Part($In, [string]$Id) {
    $In.FindFirst('Descendants', (New-Object System.Windows.Automation.PropertyCondition($element::AutomationIdProperty, $Id)))
}

function Get-Host([string]$Id) {
    foreach ($handle in [Loom.Shell]::Windows('Windows.UI.Core.CoreWindow')) {
        try { $window = $element::FromHandle($handle) } catch { continue }
        if (Find-Part $window $Id) { return $window }
    }
}

function Find-Toast([string]$HostId, [string]$Type) {
    $window = Get-Host $HostId
    if (-not $window -or [Loom.Shell]::Hidden([IntPtr]$window.Current.NativeWindowHandle)) { return }
    $named = New-Object System.Windows.Automation.PropertyCondition($element::NameProperty, $Title)
    foreach ($text in $window.FindAll('Descendants', $named)) {
        if ($text.Current.AutomationId -ne 'Title') { continue }
        for ($node = $text; $node; $node = $parents.GetParent($node)) { if ($node.Current.ClassName -eq $Type) { return $node } }
    }
}

function Find-Popup { Find-Toast 'ToastCenterScrollViewer' 'FlexibleToastView' }

function Find-Listed { Find-Toast 'NotificationCenterGrid' 'ListViewItem' }

function Press-Center {
    [Loom.Shell]::keybd_event(0x5B, 0, 0, [UIntPtr]::Zero)
    [Loom.Shell]::keybd_event(0x4E, 0, 0, [UIntPtr]::Zero)
    [Loom.Shell]::keybd_event(0x4E, 0, 2, [UIntPtr]::Zero)
    [Loom.Shell]::keybd_event(0x5B, 0, 2, [UIntPtr]::Zero)
}

function Show-Tree($Node, [int]$Depth) {
    if ($Depth -gt 14) { return }
    $now = $Node.Current
    Write-Output ((' ' * $Depth) + $now.ClassName + ' #' + $now.AutomationId + ' "' + $now.Name + '"')
    for ($child = $parents.GetFirstChild($Node); $child; $child = $parents.GetNextSibling($child)) { Show-Tree $child ($Depth + 1) }
}

function Open-Center {
    for ($try = 0; $try -lt 3; $try++) {
        if (Find-Listed) { return }
        Press-Center
        for ($wait = 0; $wait -lt 40; $wait++) {
            Start-Sleep -Milliseconds 100
            if (Find-Listed) { return }
        }
    }
    foreach ($handle in [Loom.Shell]::Windows('Windows.UI.Core.CoreWindow')) { try { Show-Tree ($element::FromHandle($handle)) 0 } catch { } }
    throw 'the notification center did not open'
}

function Wait-Still($Toast) {
    for ($still = 0; $still -lt 4; $still++) {
        $area = $Toast.Current.BoundingRectangle
        Start-Sleep -Milliseconds 150
        if ($Toast.Current.BoundingRectangle -ne $area) { $still = -1 }
    }
}

function Get-Part($Toast, [string]$Id) {
    if (-not (Find-Part $Toast $Id)) { (Find-Part $Toast 'ExpandButton').GetCurrentPattern($invoke).Invoke() }
    Wait-For { Find-Part $Toast $Id } "$Id of '$Title'"
}

if ($Step -eq 'gone') {
    for ($try = 0; $try -lt 20; $try++) {
        if (-not (Find-Popup)) { exit 0 }
        Start-Sleep -Milliseconds 100
    }
    throw "'$Title' is still on screen"
}

$place, $action = if ($Step -like 'center-*') { 'center', $Step.Substring(7) } else { 'popup', $Step }
if ($place -eq 'center') { Open-Center }
$toast = Wait-For { if ($place -eq 'center') { Find-Listed } else { Find-Popup } } "'$Title' in the $place"
Wait-Still $toast
switch ($action) {
    'shown' {
        if ($Text) {
            Add-Type -AssemblyName System.Drawing
            $area = $toast.Current.BoundingRectangle
            $image = New-Object System.Drawing.Bitmap ([int]$area.Width), ([int]$area.Height)
            $canvas = [System.Drawing.Graphics]::FromImage($image)
            $canvas.CopyFromScreen([int]$area.Left, [int]$area.Top, 0, 0, $image.Size)
            $image.Save($Text)
        }
    }
    'click' { $toast.GetCurrentPattern($invoke).Invoke() }
    'dismiss' { (Get-Part $toast 'VerbButton').GetCurrentPattern($invoke).Invoke() }
    'clear' { (Get-Part $toast 'DismissButton').GetCurrentPattern($invoke).Invoke() }
    'reply' {
        (Get-Part $toast 'Edit').GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($Text)
        Start-Sleep -Milliseconds 150
        (Get-Part $toast 'BuddyButton').GetCurrentPattern($invoke).Invoke()
    }
    default { throw "unexpected step $Step" }
}
