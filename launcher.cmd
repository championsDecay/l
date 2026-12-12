@echo off
setlocal
set "LAUNCHER_FLOW_FILE=%~f0"
set "LAUNCHER_FLOW_MODE=ui"
if exist "%~dp0launcher.exe" (
    if /I "%~1"=="--console" (
        "%~dp0launcher.exe" --console
    ) else (
        start "" "%~dp0launcher.exe"
    )
    exit /b 0
)
if /I "%~1"=="--console" goto console
set "flowWindow=-WindowStyle Hidden"
goto launch
:console
set "LAUNCHER_FLOW_MODE=console"
set "flowWindow="
:launch
powershell.exe -NoProfile -STA -NonInteractive %flowWindow% -Command "$content = [IO.File]::ReadAllText($env:LAUNCHER_FLOW_FILE); $marker = ':LAUNCHER_POWERSHELL'; $script = $content.Substring($content.LastIndexOf($marker) + $marker.Length); & ([scriptblock]::Create($script))"
set "flowExit=%ERRORLEVEL%"
if not "%flowExit%"=="0" pause
exit /b %flowExit%
:LAUNCHER_POWERSHELLfunction Start-LauncherDisplayKeepAlive {
    if(-not ('LauncherDisplayKeepAlive' -as [type])){Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading;
public static class LauncherDisplayKeepAlive {
 [DllImport("kernel32.dll")]static extern uint SetThreadExecutionState(uint flags);
 static readonly object sync=new object();static Timer timer;static bool active;static string stop;
 public const int IntervalMilliseconds=30000;
 public static bool LastSucceeded {get;private set;}
 static void Tick(object ignored){lock(sync){
  if(!active)return;
  if(!String.IsNullOrEmpty(stop)&&System.IO.File.Exists(stop)){Stop();return;}
  try{LastSucceeded=SetThreadExecutionState(0x00000002)!=0;}catch{LastSucceeded=false;}
 }}
 public static void Start(string stopFile){lock(sync){
  Stop();stop=stopFile;active=true;Tick(null);
  if(active)timer=new Timer(Tick,null,IntervalMilliseconds,IntervalMilliseconds);
 }}
 public static void Stop(){lock(sync){active=false;if(timer!=null){timer.Dispose();timer=null;}stop=null;}}
}

'@}
    [LauncherDisplayKeepAlive]::Start([string]$Config.StopFilePath)
}
function Stop-LauncherDisplayKeepAlive {if('LauncherDisplayKeepAlive' -as [type]){[LauncherDisplayKeepAlive]::Stop()}}
function Update-LauncherPlaceIdControls {
    if(-not $Ui.UsePlaceId -or -not $Ui.PlaceId){return}
    $allowed=(-not (Test-LauncherRunning $Ui.Directory) -and -not $Ui.ForceClosePending -and -not $Ui.ForceCloseTask -and -not $Ui.ExportTask -and -not $Ui.ImportTask -and -not $Ui.RenewTask -and -not (Test-LauncherUiVpnOnly) -and (-not $Ui.ServerGroup -or $Ui.ServerGroup.SelectedIndex -le 0))
    Set-LauncherUiProperty $Ui.UsePlaceId Enabled $allowed
    Set-LauncherUiProperty $Ui.PlaceId Enabled ([bool]($allowed -and $Ui.UsePlaceId.Checked))
}
function Get-LauncherPlaceIdLink {
    param($Settings)
    $value=([string]$Settings.AllEmulatorsPlaceId).Trim();$id=0L
    if($value -notmatch '^[1-9][0-9]{0,18}$' -or -not [long]::TryParse($value,[ref]$id) -or $id -le 0){throw 'Enter a valid numeric Place ID for All emulators + Games + VPN.'}
    return ('https://www.roblox.com/games/start?placeId='+$value)
}
function Test-LauncherPlaceIdJoin {
    param($Settings,[int]$Group=-1)
    if($Group -lt 0){$Group=[int]$Settings.LauncherServerGroup}
    return (-not $Settings.LauncherVpnOnly -and $Group -eq 0 -and [string]$Settings.AllEmulatorsUsePlaceId -eq '1')
}
function Update-LauncherSettingsScrollLayout {
    if(-not $Ui.SettingsScroll -or -not $Ui.Settings -or $Ui.SettingsScrollSizing){return}
    $Ui.SettingsScrollSizing=$true
    try{
        $grid=$Ui.Settings
        $grid.AutoResizeRows([Windows.Forms.DataGridViewAutoSizeRowsMode]::AllCells)
        $height=[math]::Max(60,$grid.ColumnHeadersHeight+$grid.Rows.GetRowsHeight([Windows.Forms.DataGridViewElementStates]::Visible)+2)
        if($grid.Height -ne $height){$grid.Height=$height}
    }finally{$Ui.SettingsScrollSizing=$false}
}
function Initialize-LauncherSettingsScroll {
    param($Layout,$Links,$Grid,$Tab)
    $scroll=New-Object Windows.Forms.Panel;$Ui.SettingsScroll=$scroll
    $scroll.Dock='Fill';$scroll.AutoScroll=$true;$scroll.BorderStyle='None'
    $Tab.Controls.Remove($Layout);$Tab.Controls.Add($scroll);$scroll.Controls.Add($Layout)
    $Layout.Dock='Top';$Layout.AutoSize=$true;$Layout.AutoSizeMode='GrowAndShrink'
    $Layout.RowStyles.Clear()
    $null=$Layout.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::AutoSize))
    $null=$Layout.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::AutoSize))
    $Grid.Dock='Top';$Grid.ScrollBars='None'
    $Grid.Add_RowsAdded({Update-LauncherSettingsScrollLayout})
    $Grid.Add_RowsRemoved({Update-LauncherSettingsScrollLayout})
    $Grid.Add_ColumnWidthChanged({Update-LauncherSettingsScrollLayout})
    $Grid.Add_RowHeightChanged({Update-LauncherSettingsScrollLayout})
    $Grid.Add_CellEndEdit({Update-LauncherSettingsScrollLayout})
    $scroll.Add_SizeChanged({Update-LauncherSettingsScrollLayout})
    $Grid.Add_MouseWheel({
        param($sender,$event)
        if($Ui.SettingsScroll -and $Ui.SettingsScroll.VerticalScroll.Visible){
            $offset=-$Ui.SettingsScroll.AutoScrollPosition.Y
            $step=[math]::Max(28,$Ui.Settings.Font.Height*3)
            $Ui.SettingsScroll.AutoScrollPosition=[Drawing.Point]::new(0,[int][math]::Max(0,$offset-[math]::Sign($event.Delta)*$step))
            if($event -is [Windows.Forms.HandledMouseEventArgs]){$event.Handled=$true}
        }
    })
    Update-LauncherSettingsScrollLayout
}
function Update-LauncherLogSelectionControl {
    if(-not $Ui.LogSelectionControl -or $Ui.LogSelectionRevision -eq $Ui.LogSelection.Revision){return}
    $Ui.LogSelectionUpdating=$true;$selected=[string]$Ui.LogSelectionControl.SelectedItem;$Ui.LogSelectionControl.BeginUpdate()
    try{
        $Ui.LogSelectionControl.Items.Clear();$null=$Ui.LogSelectionControl.Items.Add('All emulators');$null=$Ui.LogSelectionControl.Items.Add('General messages')
        foreach($id in $Ui.LogSelection.Ids()){$null=$Ui.LogSelectionControl.Items.Add('LDPlayer '+$id)}
        $index=$Ui.LogSelectionControl.Items.IndexOf($selected);$Ui.LogSelectionControl.SelectedIndex=[math]::Max(0,$index);$Ui.LogSelectionRevision=$Ui.LogSelection.Revision
    }finally{$Ui.LogSelectionControl.EndUpdate();$Ui.LogSelectionUpdating=$false}
}
function Initialize-LauncherLogSelectionControl {
    param($Panel)
    Initialize-LauncherLogSelection
    $label=[Windows.Forms.Label]::new();$label.Text='Show:';$label.AutoSize=$true;$label.Margin=[Windows.Forms.Padding]::new(12,7,3,0);$Panel.Controls.Add($label)
    $combo=[Windows.Forms.ComboBox]::new();$combo.DropDownStyle='DropDownList';$combo.Width=155;$combo.Margin=[Windows.Forms.Padding]::new(3,4,5,0);$Ui.LogSelectionControl=$combo
    $null=$combo.Items.Add('All emulators');$null=$combo.Items.Add('General messages');$combo.SelectedIndex=0;$Panel.Controls.Add($combo)
    $combo.Add_SelectedIndexChanged({
        if($Ui.LogSelectionUpdating -or -not $Ui.LogSelection){return}
        $selected=[string]$Ui.LogSelectionControl.SelectedItem;$id=-1
        if($selected -ceq 'General messages'){$id=-2}elseif($selected -match '^LDPlayer (\d+)$'){$id=[int]$Matches[1]}
        $Ui.Log.Text=$Ui.LogSelection.Select($id);$Ui.Log.SelectionStart=$Ui.Log.TextLength;$Ui.Log.ScrollToCaret()
    })
}
function Clear-LauncherUiLiveLog {
    if($Ui.OutputSink){$null=$Ui.OutputSink.Drain()}
    Initialize-LauncherLogSelection;$Ui.LogSelection.Clear();$Ui.LogFilter=[LauncherLiveLogFilter]::new()
    if($Ui.LogArchiveWriter){
        $Ui.LogArchiveWriter.Dispose();$Ui.LogArchiveWriter=$null
        $Ui.LogArchiveWriter=[IO.StreamWriter]::new($Ui.LogArchivePath,$false,[Text.UTF8Encoding]::new($false));$Ui.LogArchiveError=$false
    }
    $Ui.Log.Clear();$Ui.LogSelectionUpdating=$true
    try{if($Ui.LogSelectionControl){$Ui.LogSelectionControl.SelectedIndex=0}}finally{$Ui.LogSelectionUpdating=$false}
    Update-LauncherLogSelectionControl
    Set-LauncherUiProperty $Ui.LogCopyStatus Text ''
}
function Initialize-LauncherLogSelection {
    Initialize-LauncherLogUiNative
    if(-not $Ui.LogSelection){$Ui.LogSelection=[LauncherLogSelection]::new()}
}
function Invoke-LauncherCleanupCommand {
    param([string[]]$Arguments,[int]$TimeoutSeconds=$Config.CommandTimeout)
    if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before cleanup command.')}
    $allowed=$Arguments.Count -eq 1 -and $Arguments[0] -ceq 'list2'
    if(-not $allowed){
        if($Arguments.Count -lt 3 -or $Arguments[1] -cne '--index' -or $Arguments[2] -cne [string]$InstanceIndex){throw 'Cleanup command is outside its emulator.'}
        if($Arguments[0] -ceq 'quit' -and $Arguments.Count -eq 3){$allowed=$true}
        elseif($Arguments[0] -ceq 'killapp' -and $Arguments.Count -eq 5 -and $Arguments[3] -ceq '--packagename' -and $Config.GamePackages -ccontains $Arguments[4]){$allowed=$true}
        elseif($Arguments[0] -ceq 'adb' -and $Arguments.Count -eq 5 -and $Arguments[3] -ceq '--command' -and $Arguments[4] -ceq 'shell dumpsys -t 3 activity activities'){$allowed=$true}
    }
    if(-not $allowed){throw 'Cleanup may only read instance status and close its assigned app/emulator.'}
    $process=[Diagnostics.Process]::new();$info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=$Config.LdConsolePath;$info.Arguments=($Arguments|ForEach-Object{ConvertTo-NativeArgument $_}) -join ' ';$info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true;$process.StartInfo=$info;$lease=$null;$started=$false;$job=$null
    try{
        $null=New-LauncherAccountFormJob ([IntPtr]::Zero)
        $lease=Enter-LauncherAdbInterval -Arguments $Arguments
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before cleanup close command.')}
        if(-not (Start-LauncherProcess $process 'LDPlayer cleanup command')){throw 'The cleanup command did not start.'};$started=$true
        try{$job=New-LauncherAccountFormJob $process.Handle}catch{if(-not $process.HasExited){throw}}
        $stdout=$process.StandardOutput.ReadToEndAsync();$stderr=$process.StandardError.ReadToEndAsync();$watch=[Diagnostics.Stopwatch]::StartNew()
        while(-not $process.WaitForExit(100)){
            if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped during cleanup command.')}
            if($watch.Elapsed.TotalSeconds -ge [math]::Max(3,$TimeoutSeconds)){throw [TimeoutException]::new('Cleanup command timed out.')}
        }
        $remaining=[int][math]::Max(1,([math]::Max(3,$TimeoutSeconds)*1000-$watch.ElapsedMilliseconds))
        if(-not [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($stdout,$stderr),$remaining)){throw [TimeoutException]::new('Cleanup command output timed out.')}
        $reply=$stdout.GetAwaiter().GetResult()+"`n"+$stderr.GetAwaiter().GetResult()
        if($process.ExitCode -ne 0){throw ('Cleanup command failed: '+$reply.Trim())}
        return $reply.Trim()
    }finally{if($job){$job.Dispose()}elseif($started){try{if(-not $process.HasExited){$process.Kill()}}catch{}};$process.Dispose();if($lease){$lease.Dispose()}}
}
function Sync-LauncherEndpointCleanup {
    param($Workers,$Records,$Settings,$Inventory)
    if($Settings.LauncherVpnOnly -or -not $Inventory -or (Test-FlowStopRequested)){return}
    $batch=Get-LauncherEndpointCleanupBatch
    if(-not $batch -or -not $batch.Count){return}
    $Config=$Settings;$accounts=Get-HybridSavedAccounts
    foreach($record in $Records){
        if(Test-FlowStopRequested){return}
        $id=[int]$record.Id
        if($id -le 0 -or $Settings.ExcludedLdPlayerIds -contains $id -or ($Settings.LdPlayerIds -and $Settings.LdPlayerIds -notcontains $id) -or $record.BusyRole){continue}
        if(@($Workers|Where-Object{$_.Task -and $_.Record -and [int]$_.Record.Id -eq $id}).Count){continue}
        $row=$Inventory[$id]
        if(-not $row -or $row.ProcessId -le 0 -or -not $row.AndroidStarted -or $record.State.HybridBoot -ne $row.ProcessId -or $record.State.NoRootReadyBoot -ne $row.ProcessId){continue}
        if($record.CleanupRequest -and ($record.CleanupRequest.Kind -ceq 'Emulator' -or $record.CleanupRequest.Boot -ne $row.ProcessId)){continue}
        foreach($package in $record.Config.GamePackages){
            $app=if($record.State.HybridApps){$record.State.HybridApps[$package]}else{$null};$key="$id|$package"
            if(-not $app -or $app.CleanupCloseCompleted -or $app.RecoveryCloseCompleted -or $app.LastState -ceq 'Closed' -or -not $accounts.ContainsKey($key)){continue}
            if(-not ($app.Ready -or $app.Opened -or $app.OpenedUtc -or $app.LastState -cin @('InGame','Disconnected','Home'))){continue}
            $user=[long]$accounts[$key];if(-not $batch.ContainsKey($user)){continue};$sample=$batch[$user]
            if($sample.Available -and $sample.Type -eq 2 -and [long]$sample.SampleTicks -gt [long]$app.EndpointObservationSampleTicks){
                if(Test-LauncherEndpointCleanupSample $user $sample){Save-LauncherEndpointDisconnectObservation $record $package 'InGame' $row;$app.EndpointObservationSampleTicks=[long]$sample.SampleTicks}
            }
            if(-not $sample.Available -or $sample.Type -ne 0 -or [long]$sample.SampleTicks -le 0 -or [long]$sample.SampleTicks -le [long]$app.EndpointCleanupSampleTicks){continue}
            $newerAction=$false
            $joined=if($record.State.EarlyDisconnectTracking -and $record.State.EarlyDisconnectTracking.ContainsKey($package)){$record.State.EarlyDisconnectTracking[$package].JoinedUtc}else{$null}
            foreach($stamp in @($app.OpenedUtc,$app.OpenRequestUtc,$app.LinkSentUtc,$joined)){
                $firstTicks=if([long]$sample.FirstSampleTicks -gt 0){[long]$sample.FirstSampleTicks}else{[long]$sample.SampleTicks}
                if($stamp -and ([datetime]$stamp).ToUniversalTime().Ticks -ge $firstTicks){$newerAction=$true;break}
            }
            if($newerAction){continue}
            $state='Disconnected'
            if(-not (Test-LauncherEndpointCleanupSample $user $sample)){return}
            $Config=$record.Config;$reason=(Get-LauncherCleanupAppReason $package $state)+' (Roblox endpoint)'
            Add-LauncherCleanupRequest -Record $record -Settings $record.Config -Boot $row.ProcessId -Package $package -Reason $reason -Source Controller
            try{Save-LauncherEndpointDisconnectObservation $record $package $state $row}
            catch [System.Management.Automation.PipelineStoppedException]{throw}
            catch [OperationCanceledException]{throw}
            catch{Write-Host "[LDPlayer $id] Cleanup queued. Setup will retry saving the disconnect/restoration state."}
            if($record.State.PendingInstanceRestoration){Add-LauncherCleanupRequest -Record $record -Settings $record.Config -Boot $row.ProcessId -Package $package -Emulator -Reason ('Instance restoration queued: '+$record.State.PendingRecoveryReason) -Source Controller}
            $app.EndpointCleanupSampleTicks=[long]$sample.SampleTicks;$app.Ready=$false;$app.RecoveryPending=$true;$app.NeedsFreshJoin=$true;$app.RecoveryReason="Roblox endpoint reports app state: $state.";$app.LastState=$state
            $app.AttemptId=$null;$app.LinkSentUtc=$null;$app.JoiningUtc=$null;$app.Opened=$false;$app.OpenedUtc=$null;$app.OpenRequestUtc=$null;$app.NegativeCount=0;$app.LastNegativeTicks=0L;$app.RecoveryCheckUtc=$null
            if($record.LiveStatus -and $record.LiveStatus.InstanceId -eq $id){foreach($observed in @($record.LiveStatus.Apps)){if($observed.Package -ceq $package){$observed.State=$state}}}
            $record.Status='NeedsSetup';$record.NextCheckAt=[datetime]::UtcNow
        }
    }
}
function Invoke-LauncherMonitorAppCheck {
    param($Instance,$Apps)
    $base=$Config;$needsSetup=$false;$observations=@{}
    try{
        try{$windows=Get-HybridWindowSnapshot}
        catch [InvalidOperationException]{if(-not $_.Exception.Data['GameStatusReadFailed']){throw};$windows=$null}
        foreach($package in $base.GamePackages){
            if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped during monitor checks.')}
            $Config=$base.Clone();$Config.GamePackage=$package;$Config.LauncherPackage=$package;$script:PoolActivePackage=$package
            $observations[$package]=Get-LauncherSessionState -UseWindowSnapshot -WindowSnapshot $windows
        }
        foreach($package in $base.GamePackages){
            $Config=$base.Clone();$Config.GamePackage=$package;$Config.LauncherPackage=$package;$script:PoolActivePackage=$package
            $app=$Apps[$package];$state=$observations[$package]
            if($state -ceq 'Visible'){
                if($app.RecoveryPending -or $app.NeedsFreshJoin){$needsSetup=$true}
                continue
            }
            if($state -cne $app.LastState){
                $label=switch($state){'InGame'{'In game'};'Minimized'{'Hidden'};'NotResponding'{'Not responding'};default{$state}}
                Write-FlowStatus "Status: $label." -Key Status
                $app.LastState=$state
            }
            if($app.RecoveryPending -or $app.NeedsFreshJoin){
                $needsSetup=$true
                if($app.RecoveryPending -and -not $app.CleanupCloseCompleted -and -not $app.RecoveryCloseCompleted){Request-LauncherMonitorCleanup -Package $package -AlreadyClosed:($state -eq 'Closed') -Reason $(if($app.RecoveryReason){$package+': '+$app.RecoveryReason}else{Get-LauncherCleanupAppReason $package $state})}
                continue
            }
            Update-LauncherEarlyDisconnectState $package $state
            if($state -ceq 'InGame'){
                $app.Ready=$true;$app.NeedsFreshJoin=$false;$app.LinkSentUtc=$null;$app.JoiningUtc=$null;$app.OpenRequestUtc=$null;$app.RecoveryCheckUtc=$null;$app.NegativeCount=0
                Reset-JoinedAppCrashCount -Package $package;Reset-FlowStageTimeout -Stage Game
                continue
            }
            $needsSetup=$true;$app.Ready=$false
            if($state -ceq 'Joining'){continue}
            if($state -in @('Unknown','Minimized','Closed')){
                if(-not $app.AttemptId){$app.AttemptId=[guid]::NewGuid().ToString('N')}
                $app.RecoveryCheckUtc=$null
            }else{
                $app.RecoveryPending=$true;$app.RecoveryReason="Monitor detected app state: $state.";$app.NeedsFreshJoin=$true
                $app.AttemptId=$null;$app.LinkSentUtc=$null;$app.JoiningUtc=$null;$app.Opened=$false;$app.OpenedUtc=$null;$app.OpenRequestUtc=$null;$app.NegativeCount=0;$app.LastNegativeTicks=0L;$app.RecoveryCheckUtc=$null
            }
            Request-LauncherMonitorCleanup -Package $package -AlreadyClosed:($state -eq 'Closed') -Reason (Get-LauncherCleanupAppReason $package $state)
        }
        Assert-LauncherEarlyDisconnectRestoration
        if($needsSetup){Assert-PoolSetupTurn}
        return 'Monitoring'
    }finally{$Config=$base}
}
function Invoke-LauncherMonitorCleanup {
    param($Settings,$Request)
    $Config=$Settings.Clone();$InstanceIndex=[int]$Request.Id;$script:PoolRole='Cleanup'
    function Invoke-Ld {param([string[]]$Arguments,[int]$TimeoutSeconds=$Config.CommandTimeout);Invoke-LauncherCleanupCommand $Arguments $TimeoutSeconds}
    if($InstanceIndex -le 0 -or $Settings.ExcludedLdPlayerIds -contains $InstanceIndex -or -not (Test-LauncherServerGroupId $Settings $InstanceIndex)){throw 'Cleanup is outside the included emulator IDs.'}
    if($Request.Token -cnotmatch '^[a-f0-9]{32}$' -or $Request.Kind -cnotin @('App','Emulator')){throw 'Invalid cleanup request.'}
    foreach($package in @($Request.Packages)){if($Settings.GamePackages -cnotcontains $package){throw 'Cleanup package is outside the configured apps.'}}
    $result=@{Token=$Request.Token;Boot=$Request.Boot;ClosedPackages=@();EmulatorClosed=$false;Skipped=$false}
    if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before cleanup.')}
    $inventory=Get-BootInventory $Config -AllowUnavailable
    if(-not $inventory){Write-Host "[LDPlayer $InstanceIndex] Cleanup skipped: emulator list unavailable. Setup will check.";return $result}
    $current=$inventory[$InstanceIndex]
    if(-not $current -or $current.ProcessId -le 0){$result.Skipped=$true;return $result}
    if($Request.Boot -le 0 -or [long]$current.ProcessId -ne [long]$Request.Boot){$result.Skipped=$true;Write-Host "[LDPlayer $InstanceIndex] Cleanup skipped: emulator process changed.";return $result}
    $emulator=$Request.Kind -ceq 'Emulator'
    if(-not $emulator -and @($Request.Packages|Where-Object{$Request.AlreadyClosed -cnotcontains $_}).Count){
        try{$emulator=-not (Test-LauncherCleanupResponsive)}
        catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch [OperationCanceledException]{if(Test-FlowStopRequested){throw};$emulator=$true}
        catch{$emulator=$true}
        if($emulator){Write-Host "[LDPlayer $InstanceIndex] Cleanup: Android is not responding. Closing the emulator instead of its apps."}
    }
    if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before cleanup close command.')}
    if(-not $emulator){
        foreach($package in @($Request.Packages)){
            if($Request.AlreadyClosed -ccontains $package){$result.ClosedPackages+=@($package);continue}
            try{
                $reply=Invoke-Ld -Arguments @('killapp','--index',"$InstanceIndex",'--packagename',$package)
                if($reply -match '(?i)(device.*not found|device offline|cannot connect|error: closed|no devices/emulators found)'){throw [TimeoutException]::new('ADB unavailable during app cleanup.')}
                $result.ClosedPackages+=@($package);Write-Host "[LDPlayer $InstanceIndex] Cleanup sent app close: $package."
            }catch [System.Management.Automation.PipelineStoppedException]{throw}
            catch{
                if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped during app cleanup.')}
                $cleanupFailure=$_.Exception
                if($cleanupFailure.Data['LdCommandTimedOut'] -or $cleanupFailure -is [TimeoutException] -or $cleanupFailure.Message -match '(?i)(device.*not found|device offline|cannot connect|error: closed|no devices/emulators found)'){$emulator=$true;Write-Host "[LDPlayer $InstanceIndex] Cleanup: ADB became unavailable. Closing the emulator instead of its apps.";break}
                Write-Host "[LDPlayer $InstanceIndex] App cleanup unavailable. Setup will check."
            }
        }
    }
    if($emulator){
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before emulator cleanup.')}
        $null=Invoke-Ld -Arguments @('quit','--index',"$InstanceIndex")
        $result.EmulatorClosed=$true;Write-Host "[LDPlayer $InstanceIndex] Cleanup sent emulator close."
    }
    return $result
}
function Sync-LauncherMonitorCleanup {
    param($Workers,$Records,$Settings,[string]$Definitions)
    foreach($worker in @($Workers|Where-Object{$_.Role -ceq 'Cleanup' -and -not $_.Task})){$worker.Runspace.Close();$worker.Runspace.Dispose();$null=$Workers.Remove($worker)}
    if(Test-FlowStopRequested){return}
    foreach($record in @($Records|Where-Object{$_.CleanupRequest -and -not $_.BusyRole}|Sort-Object {[int]$_.Id})){
        try{$null=Start-LauncherMonitorCleanup $Workers $record $Settings $Definitions}
        catch{Write-Host "[LDPlayer $($record.Id)] Cleanup worker could not start. Will retry."}
    }
}
function Start-LauncherMonitorCleanup {
    param($Workers,$Record,$Settings,[string]$Definitions)
    if(-not $Record.CleanupRequest -or $Record.BusyRole){return $false}
    if(@($Workers|Where-Object{$_.Record -and $_.Record.Id -eq $Record.Id -and $_.Task}).Count){throw 'An emulator is already owned by a worker.'}
    $request=$Record.CleanupRequest;$runspace=$null;$task=$null;$worker=$null
    try{
        $runspace=[Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace();$runspace.ApartmentState='STA';$runspace.ThreadOptions='ReuseThread';$runspace.Open()
        $task=[Management.Automation.PowerShell]::Create();$task.Runspace=$runspace
        $null=$task.AddScript('param($Definitions,$Settings,$Request);$ErrorActionPreference="Stop";. ([scriptblock]::Create($Definitions));Invoke-LauncherMonitorCleanup $Settings $Request',$false).AddArgument($Definitions).AddArgument($Record.Config).AddArgument($request)
        $worker=@{Role='Cleanup';Number=[int]$Record.Id;Runspace=$runspace;Task=$task;Record=$Record;Handle=$null;Request=$request;ErrorSeen=$false;StopReason=$null;NextWorkCheck=[datetime]::MinValue}
        $Record.BusyRole='Cleanup';$worker.Handle=$task.BeginInvoke();$Workers.Add($worker)
        $reason=if(@($request.Reasons).Count){@($request.Reasons) -join '; '}else{'Recovery requested'}
        Write-Host "[LDPlayer $($Record.Id)] Cleanup started: $reason."
        return $true
    }catch{
        if($task){$task.Dispose()};if($runspace){$runspace.Dispose()};$Record.BusyRole='';throw
    }
}
function Get-LauncherEndpointCleanupBatch {
    Initialize-HybridStatusNative
    return [LauncherPcPresence]::CachedBatch()
}
function Add-LauncherCleanupRequest {
    param($Record,$Settings,[long]$Boot,[string]$Package,[switch]$Emulator,[switch]$AlreadyClosed,[string]$Reason='', [Parameter(Mandatory=$true)][ValidateSet('Monitor','Controller')][string]$Source)
    if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before queuing cleanup.')}
    if(($Source -ceq 'Monitor' -and $Record.BusyRole -cne 'Monitor') -or ($Source -ceq 'Controller' -and $Record.BusyRole)){throw 'Cleanup cannot enter an emulator owned by another worker.'}
    $Config=$Settings;$InstanceIndex=[int]$Record.Id;$record=$Record;$expected=$Boot
    if(-not $Emulator -and $Settings.GamePackages -cnotcontains $Package){throw 'Cleanup package is outside the configured game apps.'}
    $kind=if($Emulator){'Emulator'}else{'App'}
    $pending=$record.CleanupRequest
    if($pending -and $pending.Boot -ne $expected){throw 'The emulator process changed while queuing cleanup.'}
    if(-not $pending){$pending=@{Token=[guid]::NewGuid().ToString('N');Id=[int]$InstanceIndex;Boot=$expected;Kind=$kind;Packages=@();AlreadyClosed=@();Reasons=@()};$record.CleanupRequest=$pending}
    if(-not $Reason){$Reason=if($Emulator){'Emulator recovery requested'}else{Get-LauncherCleanupAppReason $Package $(if($AlreadyClosed){'Closed'}else{''})}}
    $Reason=([regex]::Replace($Reason,'\s+',' ')).Trim().TrimEnd('.')
    if($Reason.Length -gt 512){$Reason=$Reason.Substring(0,512)}
    if(@($pending.Reasons) -cnotcontains $Reason){$pending.Reasons=@($pending.Reasons)+@($Reason)}
    if($Emulator){$pending.Kind='Emulator'}else{
        $pending.Packages=@(@($pending.Packages)+@($Package)|Sort-Object -Unique)
        if($AlreadyClosed){$pending.AlreadyClosed=@(@($pending.AlreadyClosed)+@($Package)|Sort-Object -Unique)}
    }
}
function Get-LauncherCleanupAppReason {
    param([string]$Package,[string]$State)
    $index=[array]::IndexOf([object[]]@($Config.GamePackages),[object]$Package)
    $label=if($index -ge 0 -and $index -lt 26){'App '+[char](65+$index)}else{$Package}
    $description=switch($State){
        'Disconnected'{'disconnected'};'Home'{'outside the game (Home)'};'Unknown'{'status unavailable'}
        'Minimized'{'hidden'};'Closed'{'already closed'};'Crashed'{'crashed'};'NotResponding'{'not responding'}
        default{'recovery requested'}
    }
    return ($label+' '+$description)
}
function Update-LauncherEndpointChecks {
    param($Settings=$Config,[switch]$CachedOnly)
    if($Settings.LauncherVpnOnly){return $true}
    Initialize-HybridStatusNative
    if(-not $CachedOnly){
        $Config=$Settings
        $accounts=Get-HybridSavedAccounts
        $ids=[long[]]@($accounts.Values|Sort-Object -Unique)
        if(-not $ids.Count){return $false}
        $null=[LauncherPcPresence]::Get($ids[0],$ids,[math]::Max(1,[int]$Settings.RobloxEndpointInterval),[string]$Settings.StopFilePath,[string]$Settings.RobloxEndpointProxy)
    }
    return [LauncherPcPresence]::CanMonitor()
}
function Complete-LauncherMonitorCleanup {
    param($Worker,$Settings)
    if(-not $Worker.Task -or -not $Worker.Handle.IsCompleted){return $false}
    $record=$Worker.Record;$request=$Worker.Request
    try{
        $output=@($Worker.Task.EndInvoke($Worker.Handle));Write-EmulatorPoolTurnMessages $Worker
        $result=$output[-1]
        if(-not $Worker.ErrorSeen -and $result -and $result.Token -ceq $request.Token -and $result.Boot -eq $request.Boot -and -not $result.Skipped){
            if($result.EmulatorClosed){
                foreach($name in @('NoRootReadyBoot','NoRootAdbCheckedBoot','VpnVerifiedBoot','AppWindowSnapshotTicks','NoRootCrashCheckTicks')){$record.State[$name]=0}
                $record.State.HybridForceJoinAfterRecovery=$true
            }
            if($record.State.HybridApps){foreach($package in @($result.ClosedPackages)){
                $app=$record.State.HybridApps[$package]
                if($app){$app.Ready=$false;$app.RecoveryPending=$true;$app.RecoveryCloseCompleted=$false;$app.CleanupCloseCompleted=$true;$app.NeedsFreshJoin=$true;if(-not $app.RecoveryReason){$app.RecoveryReason='Monitor detected an unavailable or disconnected app.'}}
            }}
        }
    }catch{if(-not (Test-FlowStopRequested)){Write-Host "[LDPlayer $($record.Id)] Cleanup ended. Setup will check the current state."}}
    finally{
        if($record.CleanupRequest -and $record.CleanupRequest.Token -ceq $request.Token){$record.CleanupRequest=$null}
        $record.Status='NeedsSetup';$record.BusyRole='';$record.NextCheckAt=[datetime]::UtcNow
        $Worker.Task.Dispose();$Worker.Task=$null;$Worker.Handle=$null;$Worker.Record=$null
    }
    return $true
}
function Save-LauncherEndpointDisconnectObservation {
    param($Record,[string]$Package,[string]$State,$Instance)
    $previousTracking=$script:EarlyDisconnectTracking;$previousPending=$script:EarlyDisconnectRestorationPending;$previousInstance=$script:CurrentEmulatorInstance
    $Config=$Record.Config.Clone();$Config.GamePackage=$Package;$InstanceIndex=[int]$Record.Id
    try{
        $script:EarlyDisconnectTracking=$Record.State.EarlyDisconnectTracking;$script:EarlyDisconnectRestorationPending=$Record.State.EarlyDisconnectRestorationPending;$script:CurrentEmulatorInstance=$Instance
        Update-LauncherEarlyDisconnectState $Package $State
        if($script:EarlyDisconnectRestorationPending){
            $pending=$script:EarlyDisconnectRestorationPending
            $Record.State.PendingInstanceRestoration=$true;$Record.State.PendingRecoveryKind='Data';$Record.State.PendingRecoveryReason=[string]$pending.Reason
            Write-LauncherInstanceRestorationRequest $Config $InstanceIndex ([string]$pending.Reason)
        }
    }finally{
        $Record.State.EarlyDisconnectTracking=$script:EarlyDisconnectTracking;$Record.State.EarlyDisconnectRestorationPending=$script:EarlyDisconnectRestorationPending
        $script:EarlyDisconnectTracking=$previousTracking;$script:EarlyDisconnectRestorationPending=$previousPending;$script:CurrentEmulatorInstance=$previousInstance
    }
}
function Get-LauncherMonitorCleanupFunctionNames {return @('ConvertTo-NativeArgument','Enter-LauncherAdbInterval','Get-BootInventory','Get-UniversalAdbInterval','Initialize-LauncherAdbInterval','Invoke-LauncherCleanupCommand','Invoke-LauncherMonitorCleanup','New-LauncherAccountFormJob','Start-LauncherProcess','Test-FlowStopRequested','Test-LauncherCleanupResponsive','Test-LauncherServerGroupId')}
function Test-LauncherEndpointCleanupSample {
    param([long]$User,$Sample)
    return [LauncherPcPresence]::IsCurrentSample($User,[long]$Sample.SampleTicks,[int]$Sample.Type)
}
function Test-LauncherCleanupResponsive {
    $reply=Invoke-Ld -Arguments @('adb','--index',"$InstanceIndex",'--command','shell dumpsys -t 3 activity activities') -TimeoutSeconds ([math]::Max(3,[math]::Min(10,[int]$Config.CommandTimeout)))
    return ($reply -notmatch '(?i)(DUMP TIMEOUT|device.*not found|device offline|cannot connect|error: closed)' -and $reply -match 'ACTIVITY MANAGER ACTIVITIES|mResumedActivity:|ResumedActivity:')
}
function Request-LauncherMonitorCleanup {
    param([string]$Package,[switch]$Emulator,[switch]$AlreadyClosed,[string]$Reason='')
    if($script:PoolRole -ne 'Monitor' -or -not $PoolWorkerControl){throw 'Cleanup can only be queued by the owning monitor.'}
    if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before queuing cleanup.')}
    $record=$PoolWorkerControl
    if($record.BusyRole -cne 'Monitor'){throw 'The monitor no longer owns this emulator.'}
    if(-not $Emulator -and $Config.GamePackages -cnotcontains $Package){throw 'Cleanup package is outside the configured game apps.'}
    $boot=$script:CurrentEmulatorInstance
    $expected=if($boot){[long]$boot.ProcessId}elseif($script:AppDataBootIdentity){[long]$script:AppDataBootIdentity}else{0L}
    Add-LauncherCleanupRequest -Record $record -Settings $Config -Boot $expected -Package $Package -Emulator:$Emulator -AlreadyClosed:$AlreadyClosed -Reason $Reason -Source Monitor
}
function Get-LauncherRenewalAppPlan {
    param($Settings,[string]$Data,$Saved,[string]$Directory,$Template)
    $disk=[LauncherOfflineDisk]::new($Data);$batches=[Collections.Generic.List[object]]::new();$proofs=@{};$now=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    try{
        foreach($package in @($Saved.Packages)){
            foreach($app in @($Saved.Apps.$package.Scopes)){
            $lines=[Collections.Generic.List[string]]::new()
            $root=[string]$app.Root
            if(-not $disk.ImportPathExists($root)){throw ("LDPlayer 0 / $root : the matching app-data root is missing. Initialize the app in template 0 and resume renewal.")}
            $owner=$disk.SessionRootOwners($root);$tree=@{};foreach($entry in @($disk.SessionRootTree($package,$root))){$tree[[string]$entry.Path]=$entry}
            $protected='files/cloneSettings.json';$keep=$root -ceq ('data/'+$package) -and $Settings.GamePackages -contains $package
            $records=@($app.Entries|Where-Object{-not ($keep -and $_.Path -ceq $protected)})
            $desired=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            $remove=@($tree.Keys|Where-Object{$tree[$_].Kind -ne 'Directory' -and -not ($keep -and $_ -ceq $protected)})
            foreach($entry in $records){
                if($tree.ContainsKey([string]$entry.Path) -and $tree[[string]$entry.Path].Kind -eq 'Directory' -and $entry.Kind -ne 'Directory'){throw 'A source app file conflicts with a template directory. The original app data was kept.'}
                $lines.Add("S`t/"+$root+'/'+$entry.Path)
                $null=$desired.Add([string]$entry.Path)
            }
            if($records.Count -gt 19000){throw ("Renewal root /$root has $($records.Count) security labels; the per-root limit is 19000. Nothing was installed.")}
            foreach($relative in @($remove|Sort-Object {$_.Split('/').Count} -Descending)){$lines.Add("R`t/"+$root+'/'+$relative)}
            $verify=[Collections.Generic.List[LauncherImportEntry]]::new()
            foreach($entry in @($records|Sort-Object {$_.Path.Split('/').Count},Path)){
                $uid=if($entry.Uid -eq $app.Uid){$owner[0]}else{$entry.Uid};$gid=if($entry.Gid -eq $app.Gid){$owner[1]}else{$entry.Gid};$path=$root+'/'+$entry.Path
                $kind=if($entry.Kind -eq 'Directory'){'D'}elseif($entry.Kind -eq 'Link'){'L'}else{'F'};$row=@($kind,('/'+$path),$entry.Mode,$uid,$gid,$now)
                if($kind -eq 'L'){$row+=@([string]$entry.Link)}elseif($kind -eq 'F'){$row+=@((Join-Path $Directory "$package/$($entry.File)"),$entry.Hash,$entry.Length)}
                foreach($value in $row){if([string]$value -match '[\r\n\t]'){throw 'Unsupported renewal edit path.'}};$lines.Add(($row -join "`t"))
                $proof=[LauncherImportEntry]::new();$proof.Path=$path;$proof.Type=if($kind -eq 'D'){'5'}elseif($kind -eq 'L'){'2'}else{'0'};$proof.Mode=$entry.Mode;$proof.Uid=$uid;$proof.Gid=$gid;$proof.Size=$entry.Length;$proof.Hash=$entry.Hash;$proof.Link=$entry.Link;$verify.Add($proof)
            }
            $verifiedEntries=$verify.ToArray()
            $proofs[$root]=@{Package=$package;Entries=$verifiedEntries;Uid=$owner[0];Gid=$owner[1];Removed=@($remove|Where-Object{-not $desired.Contains([string]$_)}|ForEach-Object{$root+'/'+$_})}
            if($lines.Count){$batches.Add(@{Root=$root;Lines=$lines.ToArray();Entries=$verifiedEntries})}
            }
        }
        Test-LauncherCopiedAndroidIdentityFiles $disk $Template.Proofs
    }finally{$disk.Dispose()}
    return @{Batches=$batches.ToArray();Apps=$proofs}
}
function Invoke-LauncherRenewalAppData {
    param($Settings,[string]$Data,$Saved,[string]$Directory,$Template,[string]$Work,[string]$StopPath)
    $plan=Get-LauncherRenewalAppPlan $Settings $Data $Saved $Directory $Template;$tools=Initialize-LauncherTargetedEditor $Settings $StopPath;$index=0
    foreach($batch in $plan.Batches){
        if([IO.File]::Exists($StopPath)){throw [OperationCanceledException]::new('Renewal stopped during app-data transfer. Resume will use a fresh template.')}
        $ops=Join-Path $Work ('renewal-edits-'+($index++)+'.tsv');[IO.File]::WriteAllText($ops,($batch.Lines -join "`n")+"`n",[Text.UTF8Encoding]::new($false))
        $result=Invoke-LauncherOfflineTool $tools.Editor @($tools.Directory,$Data,$ops,$StopPath) $Work $StopPath
        if($result.ExitCode){throw ("Renewal app-data transfer failed for /$($batch.Root): "+$result.Error.Trim())}
        $verified=ConvertFrom-Json $result.Output;$files=@($batch.Entries|Where-Object Type -EQ '0');$bytes=0L;foreach($file in $files){$bytes+=$file.Size}
        if($verified.VerifiedInputFiles -ne $files.Count -or [long]$verified.VerifiedInputBytes -ne $bytes){throw ("The editor did not verify every transferred file under /$($batch.Root).")}
    }
    Test-LauncherRenewalAppData $Data $plan $StopPath $Template
    return $plan
}
function Invoke-LauncherRenewalOne {
    param($Settings,$Journal,$Row,$Template,[string]$Directory,[string]$State,[string]$StopPath)
    $id=[int]$Row.Id;$root=Join-Path $Settings.LdPlayerInstallPath "vms/leidian$id";$source=Join-Path $Directory "apps-$id";$stage=''
    Assert-LauncherManagedPath $root (Join-Path $Settings.LdPlayerInstallPath 'vms')
    if($Row.Phase -ceq 'Completed'){return}
    if($Row.Phase -ceq 'Verified'){
        Complete-LauncherRenewalCleanup $Settings $Row $source $StopPath;$Row.Phase='Completed';Write-TemplateStageManifest $State $Journal;return
    }
    Assert-LauncherRenewalContinue $Settings $StopPath
    if($Row.Phase -ceq 'Pending'){
        Remove-LauncherRenewalDirectory $source $Directory
        Write-Host "LDPlayer $id : saving current Delta A/B and PIA app data..."
        Save-LauncherRenewalAppData $Settings $id $source $StopPath
        $Row.Phase='Captured';Write-TemplateStageManifest $State $Journal
    }
    $saved=Read-LauncherRenewalAppData $source $id (@($Settings.GamePackages)+@('com.privateinternetaccess.android'))
    $attempt=[guid]::NewGuid().ToString('N');$stage=Join-Path $root ('.session-recovery-'+$attempt)
    foreach($old in Get-ChildItem -LiteralPath $root -Directory -Force -Filter '.session-recovery-*'){if($old.Name -match '^\.session-recovery-[a-f0-9]{32}$'){Remove-LauncherSessionRecoveryStage $old.FullName $root}}
    [IO.Directory]::CreateDirectory($stage)|Out-Null;Protect-DiskBackupDirectory $stage
    try{
        Write-Host "LDPlayer $id : copying a fresh LDPlayer 0 template..."
        foreach($name in @('data.vmdk','sdcard.vmdk')){Assert-LauncherRenewalContinue $Settings $StopPath;Copy-LauncherRenewalDisk (Join-Path $Template.Directory $name) (Join-Path $stage $name)}
        $plan=New-LauncherCachedRestorationPlan $Settings $id $Template '' '' $attempt
        $plan.IdentityFiles=$Template.Proofs
        $proof=Invoke-LauncherRenewalAppData $Settings (Join-Path $stage 'data.vmdk') $saved $source $Template $stage $StopPath
        foreach($name in @('data.vmdk','sdcard.vmdk')){Set-TemplateDiskHostUuid (Join-Path $stage $name) $(if($name -ceq 'data.vmdk'){$plan.DataUuid}else{$plan.SdUuid})}
        Write-ReplacementTextFile (Join-Path $stage 'leidian.vbox') $plan.VmText $root;Write-ReplacementTextFile (Join-Path $stage 'leidian.config') $plan.ConfigText $root
        Test-LauncherRecoveryIdentity $Settings $id $plan $stage (Join-Path $stage 'leidian.config')
        Assert-LauncherRenewalContinue $Settings $StopPath
        $Row.Phase='Installing';Write-TemplateStageManifest $State $Journal
        foreach($name in @('data.vmdk','sdcard.vmdk','leidian.vbox','leidian.config')){
            Assert-LauncherRenewalContinue $Settings $StopPath
            $target=if($name -ceq 'leidian.config'){Join-Path $Settings.LdPlayerInstallPath "vms/config/leidian$id.config"}else{Join-Path $root $name}
            Assert-LauncherManagedPath $target (Join-Path $Settings.LdPlayerInstallPath 'vms');Set-LauncherRenewalFile (Join-Path $stage $name) $target
        }
        Assert-LauncherRenewalContinue $Settings $StopPath;Test-LauncherRecoveryIdentity $Settings $id $plan $root (Join-Path $Settings.LdPlayerInstallPath "vms/config/leidian$id.config")
        Test-LauncherRenewalAppData (Join-Path $root 'data.vmdk') $proof $StopPath $Template
        $Row|Add-Member NoteProperty Receipt (Get-LauncherRenewalReceipt $Settings $id) -Force;$Row.Phase='Verified';Write-TemplateStageManifest $State $Journal
        Complete-LauncherRenewalCleanup $Settings $Row $source $StopPath
        $Row.Phase='Completed';Write-TemplateStageManifest $State $Journal
        Write-Host "LDPlayer $id : renewal verified; old backup and temporary app data deleted."
    }finally{if($stage -and [IO.Directory]::Exists($stage)){Remove-LauncherSessionRecoveryStage $stage $root}}
}
function Remove-LauncherRenewalDirectory {
    param([string]$Path,[string]$Root)
    Assert-LauncherManagedPath $Path $Root
    if([IO.Path]::GetFullPath($Path) -ieq [IO.Path]::GetFullPath($Root)){throw 'Refusing to remove the renewal root.'}
    if([IO.Directory]::Exists($Path)){foreach($item in Get-ChildItem -LiteralPath $Path -Recurse -Force){Assert-LauncherManagedPath $item.FullName $Root};[IO.Directory]::Delete($Path,$true)}
}
function Start-LauncherUiRenewal {
    if($Ui.RenewTask){[IO.File]::WriteAllText($Ui.RenewTask.StopPath,'stop');Set-LauncherUiProperty $Ui.Renew Text 'Stopping renewal...';return}
    if((Test-LauncherRunning $Ui.Directory) -or ($Ui.Process -and -not $Ui.Process.HasExited) -or $Ui.ExportTask -or $Ui.ImportTask -or $Ui.AccountFormTask -or $Ui.ArrangeTask -or $Ui.ForceCloseTask -or $Ui.ForceClosePending){throw 'Stop the tool and wait for other operations before renewing emulators.'}
    $settings=Read-FlowConfig $Ui.ConfigPath;$reset=Get-LauncherResetSettings $Ui.ConfigPath;foreach($key in $reset.Keys){$settings[$key]=$reset[$key]}
    Assert-LauncherRenewalClosed $settings
    $inventory=Get-BootInventory $settings;$journal=Read-LauncherRenewal $settings
    $count=if($journal -and $journal.Phase -cne 'Completed'){@($journal.Rows|Where-Object Phase -CNE 'Completed').Count}else{@($inventory.Keys|Where-Object{[int]$_ -gt 0 -and $settings.ExcludedLdPlayerIds -notcontains [int]$_}).Count}
    if(-not $count){throw 'No non-excluded emulator is available to renew.'}
    $message="Renew $count emulator(s) using LDPlayer 0?`r`n`r`nKeeps emulator IDs and transfers their current Delta A/B and PIA VPN private app data. Uses template 0's system data, Android identifiers, MAC address and SD card, with unique VM/disk UUIDs. LDPlayer 0 and excluded emulators are skipped.`r`n`r`nEach verified renewal deletes that emulator's old backup and temporary app data. Unfinished transfers are retained for resuming from a fresh template copy. All emulators must remain closed; this does not launch them."
    if([Windows.Forms.MessageBox]::Show($Ui.Form,$message,'Renew all emulators',[Windows.Forms.MessageBoxButtons]::YesNo,[Windows.Forms.MessageBoxIcon]::Warning) -ne [Windows.Forms.DialogResult]::Yes){return}
    $text=[IO.File]::ReadAllText($Ui.LauncherPath);$marker=':LAUNCHER_'+'POWERSHELL';$t=$null;$e=$null;$ast=[Management.Automation.Language.Parser]::ParseInput($text.Substring($text.LastIndexOf($marker)+$marker.Length),[ref]$t,[ref]$e);if($e.Count){throw 'Could not prepare emulator renewal.'}
    $definitions=$ast.FindAll({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst]},$true).Extent.Text -join "`n";$worker=[Management.Automation.PowerShell]::Create()
    $stop=Join-Path ([IO.Path]::GetTempPath()) ('launcher-renewal-'+[guid]::NewGuid().ToString('N')+'.stop')
    try{
        $null=$worker.AddScript('param($Definitions,$Settings,$StopPath);$ErrorActionPreference="Stop";. ([scriptblock]::Create($Definitions));Invoke-LauncherRenewal $Settings $StopPath').AddArgument($definitions).AddArgument($settings).AddArgument($stop)
        $Ui.RenewTask=@{Worker=$worker;Handle=$worker.BeginInvoke();StopPath=$stop;InfoRead=0};Set-LauncherUiProperty $Ui.Renew Text 'Cancel renewal'
        foreach($name in @('Start','Stop','Save','Reload','Reset','SkipRepair','ExportData','ImportData','AccountForm','Arrange','InstancesPerRow','ServerGroup','PiaGroup','PiaRefresh','PiaCaptureCurrent','LaunchMode','ForceClose','StopClose','CloseEmulators')){Set-LauncherUiProperty $Ui[$name] Enabled $false}
        foreach($name in @('Settings','ServerLinks','GroupServerLink','EndpointProxy')){Set-LauncherUiProperty $Ui[$name] ReadOnly $true}
        if($Ui.Tabs){$Ui.Tabs.SelectedTab=$Ui.LogTab};Set-LauncherUiProperty $Ui.Status Text 'Renewing emulators - keep all instances closed'
        Add-LauncherUiLog "Emulator renewal started. Current Delta A/B and PIA data will transfer to fresh template copies.`r`n"
    }catch{$worker.Dispose();throw}
}
function Copy-LauncherRenewalDisk {
    param([string]$Source,[string]$Target)
    [IO.File]::Copy($Source,$Target,$true);Flush-ReplacementFile $Target
    if(([IO.FileInfo]$Source).Length -ne ([IO.FileInfo]$Target).Length -or (Get-TemplateDiskDescriptor $Source).Uuid -ine (Get-TemplateDiskDescriptor $Target).Uuid){throw 'The fresh template disk copy did not verify.'}
}
function Assert-LauncherRenewalTemplateApps {
    param($Settings,[string]$Data)
    Initialize-OfflineDiskNative;$probe=[LauncherOfflineDisk]::new($Data)
    try{foreach($package in (@($Settings.GamePackages)+@('com.privateinternetaccess.android'))){try{$null=$probe.ImportOwners($package)}catch{throw ("LDPlayer 0 / $package : app data is missing. Initialize the app in template 0, close it, then resume renewal.")}}}finally{$probe.Dispose()}
}
function Get-LauncherRenewalPath {
    param($Settings)
    return (Join-Path (Get-LauncherConfigRoot $Settings.ConfigFilePath) 'restore/emulator-renewal.json')
}
function Complete-LauncherUiRenewal {
    $task=$Ui.RenewTask;if(-not $task){return}
    while($task.InfoRead -lt $task.Worker.Streams.Information.Count){Add-LauncherUiLog ([string]$task.Worker.Streams.Information[$task.InfoRead].MessageData+"`r`n");$task.InfoRead++}
    if(-not $task.Handle.IsCompleted -or $task.Completing){return};$task.Completing=$true
    try{
        $output=@($task.Worker.EndInvoke($task.Handle));if($task.Worker.HadErrors){throw $task.Worker.Streams.Error[0].Exception}
        $message='Renewed '+$output[-1].Count+' emulator(s). IDs kept; backups and temporary transfer data deleted.';Add-LauncherUiLog ($message+"`r`n");Show-LauncherAppDataNotice $message 'Renewal complete'
        $Ui.AccountsFingerprint=$null
    }catch{
        $message='Renewal did not finish: '+$_.Exception.GetBaseException().Message+' Use Renew all emulators to resume.';Add-LauncherUiLog ($message+"`r`n")
        if(-not [IO.File]::Exists($task.StopPath)){Show-LauncherAppDataNotice $message 'Emulator renewal' -Failure}
    }finally{$task.Worker.Dispose();if([IO.File]::Exists($task.StopPath)){[IO.File]::Delete($task.StopPath)};$Ui.RenewTask=$null;Set-LauncherUiProperty $Ui.Renew Text 'Renew all emulators'}
}
function Assert-LauncherRenewalClosed {
    param($Settings)
    try{Assert-AllBackupEmulatorsClosed $Settings}catch{throw 'Close all LDPlayer instances and their background processes before renewing emulators, including LDPlayer 0.'}
}
function Initialize-LauncherRenewalControl {
    if($Ui.Renew){return}
    $button=New-Object LauncherDarkButton;$button.Text='Renew all emulators';$button.Size=[Drawing.Size]::new(165,30);$Ui.Renew=$button
    $button.Add_Click({try{Start-LauncherUiRenewal}catch{Add-LauncherUiLog ($_.Exception.GetBaseException().Message+"`r`n");Show-LauncherAppDataNotice $_.Exception.GetBaseException().Message 'Emulator renewal' -Failure}})
}
function Save-LauncherRenewalAppData {
    param($Settings,[int]$Id,[string]$Directory,[string]$StopPath)
    $source=Get-LauncherRenewalDataPath $Settings $Id;$packages=@($Settings.GamePackages)+@('com.privateinternetaccess.android')
    $manifest=Join-Path $Directory 'apps.json';$apps=@{};$lock=$null;$disk=$null;$count=0
    [IO.Directory]::CreateDirectory($Directory)|Out-Null;Protect-DiskBackupDirectory $Directory
    try{
        Assert-LauncherRenewalContinue $Settings $StopPath;$lock=[IO.File]::Open($source,'Open','Read','Read');Initialize-OfflineDiskNative;$disk=[LauncherOfflineDisk]::new($source)
        foreach($package in $packages){
            $folder=Join-Path $Directory $package;[IO.Directory]::CreateDirectory($folder)|Out-Null;$scopes=@();$roots=@('data/'+$package);if($disk.ImportPathExists('user_de/0/'+$package)){$roots+=@('user_de/0/'+$package)}
            foreach($root in $roots){$owner=$disk.SessionRootOwners($root);$entries=[Collections.Generic.List[object]]::new()
            foreach($entry in @($disk.SessionRootTree($package,$root))){
                if([IO.File]::Exists($StopPath)){throw [OperationCanceledException]::new('Stopped while saving current app data.')}
                if($entry.Kind -in @('Socket','Fifo')){continue};Assert-LauncherSessionRelativePath $entry.Path
                if($entry.Kind -eq 'Link'){Assert-LauncherSessionRelativePath $entry.Link}
                $file='';$hash='';if($entry.Kind -eq 'File'){$file='f'+($count++).ToString('D6')+'.bin';$hash=$disk.SaveSessionTreeFile(($root+'/'+$entry.Path),(Join-Path $folder $file),$StopPath)}
                $entries.Add(@{Path=$entry.Path;Kind=$entry.Kind;Length=$entry.Length;Uid=$entry.Uid;Gid=$entry.Gid;Mode=$entry.Mode;Link=$entry.Link;File=$file;Hash=$hash})
                if($entries.Count -gt 18000){throw "LDPlayer $Id / $package exceeds the targeted editor's file limit. Nothing was installed."}
            }
            $scopes+=@{Root=$root;Uid=$owner[0];Gid=$owner[1];Mode=$owner[2];Entries=$entries.ToArray()}
            }
            $apps[$package]=@{Scopes=$scopes}
        }
        Assert-LauncherRenewalContinue $Settings $StopPath;Write-TemplateStageManifest $manifest @{Version=1;Id=$Id;Packages=$packages;Apps=$apps}
    }finally{if($disk){$disk.Dispose()};if($lock){$lock.Dispose()}}
}
function Clear-LauncherRenewalState {
    param($Settings)
    $journal=Read-LauncherRenewal $Settings;$state=Get-LauncherRenewalPath $Settings
    if($journal){Remove-LauncherRenewalDirectory (Join-Path ([IO.Path]::GetDirectoryName($state)) ('renewal-'+$journal.Token)) ([IO.Path]::GetDirectoryName($state));[IO.File]::Delete($state)}
}
function Initialize-LauncherRenewalTemplate {
    param($Settings,[string]$Directory,[string]$StopPath,[string]$Token)
    $target=Join-Path $Directory 'template';$manifest=Join-Path $target 'template.json';$source=Get-LauncherTemplateFiles $Settings;$stamps=Get-LauncherRenewalTemplateStamps $source
    if([IO.File]::Exists($manifest)){
        $saved=ConvertFrom-Json ([IO.File]::ReadAllText($manifest));if($saved.Token -cne $Token -or $saved.State -cne 'Ready'){throw 'The pinned renewal template is invalid.'}
        $reusable=[bool]$saved.SourceStamps
        foreach($name in @('data.vmdk','sdcard.vmdk','template.config','template.vbox')){
            if(-not [IO.File]::Exists((Join-Path $target $name)) -or ([IO.FileInfo](Join-Path $target $name)).Length -ne $saved.Lengths.$name){$reusable=$false}
            foreach($key in @('Length','Ticks','Proof')){if([string]$saved.SourceStamps.$name.$key -cne [string]$stamps[$name][$key]){$reusable=$false}}
        }
        if($reusable){return @{Directory=$target;Token=$Token;Proofs=@($saved.Proofs)}}
    }
    Remove-LauncherRenewalDirectory $target $Directory
    $stage=Join-Path $Directory ('.session-recovery-'+[guid]::NewGuid().ToString('N'));[IO.Directory]::CreateDirectory($stage)|Out-Null
    $locks=[Collections.Generic.List[object]]::new()
    try{
        foreach($file in @($source.ConfigFile,$source.VmFile,(Join-Path $source.VmDirectory 'data.vmdk'),(Join-Path $source.VmDirectory 'sdcard.vmdk'))){$locks.Add([IO.File]::Open($file,'Open','Read','Read'))}
        Assert-LauncherRenewalContinue $Settings $StopPath
        $stamps=Get-LauncherRenewalTemplateStamps $source
        foreach($name in @('data.vmdk','sdcard.vmdk')){Copy-LauncherRenewalDisk (Join-Path $source.VmDirectory $name) (Join-Path $stage $name)}
        [IO.File]::Copy($source.ConfigFile,(Join-Path $stage 'template.config'));[IO.File]::Copy($source.VmFile,(Join-Path $stage 'template.vbox'))
        $null=Repair-LauncherRestoredJournal $Settings (Join-Path $stage 'data.vmdk') $stage $StopPath
        $null=New-LauncherCachedRestorationPlan $Settings 1 @{Directory=$stage;Token=$Token} '' '' ([guid]::NewGuid().ToString('N'))
        Assert-LauncherRenewalTemplateApps $Settings (Join-Path $stage 'data.vmdk')
        $proofs=@(Get-LauncherTemplateAndroidIdentityFiles @{VmDirectory=$stage} -ClonePackages $Settings.GamePackages)
        $lengths=@{};foreach($name in @('data.vmdk','sdcard.vmdk','template.config','template.vbox')){$lengths[$name]=([IO.FileInfo](Join-Path $stage $name)).Length}
        Write-TemplateStageManifest (Join-Path $stage 'template.json') @{Token=$Token;State='Ready';Lengths=$lengths;Proofs=$proofs;SourceStamps=$stamps}
        Assert-LauncherRenewalContinue $Settings $StopPath;[IO.Directory]::Move($stage,$target)
        return @{Directory=$target;Token=$Token;Proofs=$proofs}
    }finally{foreach($handle in $locks){$handle.Dispose()};if([IO.Directory]::Exists($stage)){Remove-LauncherRenewalDirectory $stage $Directory}}
}
function Test-LauncherRenewalAppData {
    param([string]$Data,$Proof,[string]$StopPath,$Template)
    $disk=[LauncherOfflineDisk]::new($Data)
    try{
        foreach($root in $Proof.Apps.Keys){$app=$Proof.Apps[$root];$disk.VerifyImported($app.Entries,$app.Package,$app.Uid,$app.Gid,$StopPath);foreach($path in $app.Removed){if($disk.ImportPathExists($path)){throw 'An old template app file remains after renewal.'}}}
        Test-LauncherCopiedAndroidIdentityFiles $disk $Template.Proofs
    }finally{$disk.Dispose()}
}
function Assert-LauncherRenewalContinue {
    param($Settings,[string]$StopPath)
    if([IO.File]::Exists($StopPath)){throw [OperationCanceledException]::new('Renewal stopped. Use Renew all emulators to resume; unfinished transfers were kept.')}
    Assert-LauncherRenewalClosed $Settings
}
function Get-LauncherRenewalReceipt {
    param($Settings,[int]$Id)
    $root=Join-Path $Settings.LdPlayerInstallPath "vms/leidian$Id";$files=@{}
    foreach($name in @('data.vmdk','sdcard.vmdk','leidian.vbox','leidian.config')){
        $path=if($name -ceq 'leidian.config'){Join-Path $Settings.LdPlayerInstallPath "vms/config/leidian$Id.config"}else{Join-Path $root $name}
        $item=Get-Item -LiteralPath $path;$files[$name]=@{Length=$item.Length;Ticks=$item.LastWriteTimeUtc.Ticks;Proof=$(if($name -like '*.vmdk'){(Get-TemplateDiskDescriptor $path).Uuid}else{(Get-FileHash -LiteralPath $path).Hash})}
    }
    return $files
}
function Complete-LauncherRenewalCleanup {
    param($Settings,$Row,[string]$Source,[string]$StopPath)
    Assert-LauncherRenewalContinue $Settings $StopPath
    $current=Get-LauncherRenewalReceipt $Settings ([int]$Row.Id)
    foreach($name in @('data.vmdk','sdcard.vmdk','leidian.vbox','leidian.config')){foreach($key in @('Length','Ticks','Proof')){if([string]$current[$name][$key] -cne [string]$Row.Receipt.$name.$key){throw 'A renewed emulator changed before cleanup completed. Its remaining transfer data was kept.'}}}
    $root=Get-DiskBackupRoot $Settings;Remove-LauncherRenewalDirectory (Join-Path $root ([string][int]$Row.Id)) $root
    $pending=Get-InstanceRestorationPath $Settings ([int]$Row.Id)
    if([IO.File]::Exists($pending)){Assert-LauncherManagedPath $pending (Get-LauncherConfigRoot $Settings.ConfigFilePath);[IO.File]::Delete($pending)}
    Clear-LauncherRestorationPiaRequest $Settings ([int]$Row.Id)
    Remove-LauncherRenewalDirectory $Source ([IO.Path]::GetDirectoryName($Source))
}
function Get-LauncherRenewalTemplateStamps {
    param($Template)
    $files=@{'data.vmdk'=(Join-Path $Template.VmDirectory 'data.vmdk');'sdcard.vmdk'=(Join-Path $Template.VmDirectory 'sdcard.vmdk');'template.config'=$Template.ConfigFile;'template.vbox'=$Template.VmFile};$stamps=@{}
    foreach($name in $files.Keys){$item=Get-Item -LiteralPath $files[$name];$stamps[$name]=@{Length=$item.Length;Ticks=$item.LastWriteTimeUtc.Ticks;Proof=$(if($name -like '*.vmdk'){(Get-TemplateDiskDescriptor $item.FullName).Uuid}else{(Get-FileHash -LiteralPath $item.FullName).Hash})}}
    return $stamps
}
function Get-LauncherRenewalDataPath {
    param($Settings,[int]$Id)
    $path=Join-Path $Settings.LdPlayerInstallPath "vms/leidian$Id/data.vmdk";Assert-LauncherManagedPath $path (Join-Path $Settings.LdPlayerInstallPath 'vms');return $path
}
function Read-LauncherRenewal {
    param($Settings)
    $path=Get-LauncherRenewalPath $Settings
    if(-not [IO.File]::Exists($path)){return $null}
    $row=ConvertFrom-Json ([IO.File]::ReadAllText($path))
    if($row.Version -ne 1 -or $row.Kind -cne 'EmulatorRenewal' -or $row.Token -cnotmatch '^[a-f0-9]{32}$' -or $row.Phase -notin @('Working','Completed') -or $row.InstallPath -ine [IO.Path]::GetFullPath($Settings.LdPlayerInstallPath)){throw 'The saved emulator-renewal record is invalid or belongs to another LDPlayer installation.'}
    $seen=[Collections.Generic.HashSet[int]]::new()
    foreach($item in @($row.Rows)){if($item.Id -le 0 -or -not $seen.Add([int]$item.Id) -or $item.Phase -notin @('Pending','Captured','Installing','Verified','Completed')){throw 'The emulator-renewal records are invalid.'}}
    if(-not $seen.Count){throw 'The emulator-renewal list is empty.'}
    return $row
}
function Read-LauncherRenewalAppData {
    param([string]$Directory,[int]$Id,[string[]]$Packages)
    $saved=ConvertFrom-Json ([IO.File]::ReadAllText((Join-Path $Directory 'apps.json')))
    if($saved.Version -ne 1 -or $saved.Id -ne $Id -or (@($saved.Packages|Sort-Object) -join ',') -cne (@($Packages|Sort-Object) -join ',')){throw 'The saved renewal app data does not match its emulator or apps.'}
    foreach($package in $Packages){
        if(-not $saved.Apps.$package){throw 'A renewal app-data package is missing.'};$roots=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach($scope in @($saved.Apps.$package.Scopes)){
        if($scope.Root -cnotin @(('data/'+$package),('user_de/0/'+$package)) -or -not $roots.Add([string]$scope.Root)){throw 'Invalid renewal app-data root.'}
        $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach($entry in @($scope.Entries)){
            Assert-LauncherSessionRelativePath $entry.Path
            if(-not $seen.Add([string]$entry.Path) -or $entry.Kind -notin @('File','Directory','Link') -or $entry.Mode -lt 0 -or $entry.Mode -gt 4095){throw 'Invalid renewal app-data entry.'}
            if($entry.Kind -eq 'Link'){Assert-LauncherSessionRelativePath $entry.Link}
            if($entry.Kind -eq 'File'){
                if($entry.File -cnotmatch '^f[0-9]{6,9}\.bin$' -or $entry.Hash -notmatch '^[A-Fa-f0-9]{64}$' -or $entry.Length -lt 0){throw 'Invalid renewal file metadata.'}
                $path=Join-Path $Directory "$package/$($entry.File)";Assert-LauncherManagedPath $path $Directory
                if(-not [IO.File]::Exists($path) -or ([IO.FileInfo]$path).Length -ne $entry.Length){throw 'A saved renewal input file is missing or incomplete.'}
            }
        }
        }
        if(-not $roots.Contains('data/'+$package)){throw 'Private app data is missing from renewal.'}
    }
    return $saved
}
function Invoke-LauncherRenewal {
    param($Settings,[string]$StopPath)
    $Config=$Settings;$Config.StopFilePath=$StopPath;$directory=Get-LauncherConfigRoot $Settings.ConfigFilePath;$state=Get-LauncherRenewalPath $Settings
    $mutexes=@();$held=@();$locks=[Collections.Generic.List[object]]::new()
    try{
        foreach($name in @((Get-LauncherRunPaths $directory).MutexName,$Settings.ResetMutexName,$Settings.RestoreMutexName)){
            $mutex=[Threading.Mutex]::new($false,$name);$mutexes+=,$mutex;$acquired=$false;try{$acquired=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$acquired=$true};$held+=,$acquired;if(-not $acquired){throw 'Stop the tool and other emulator operations before renewing emulators.'}
        }
        Assert-LauncherRenewalContinue $Settings $StopPath;$inventory=Get-BootInventory $Settings
        if(-not $inventory.ContainsKey(0)){throw 'LDPlayer 0 must exist as the renewal template.'}
        $journal=Read-LauncherRenewal $Settings
        if(-not $journal -or $journal.Phase -ceq 'Completed'){
            $ids=@($inventory.Keys|Where-Object{[int]$_ -gt 0 -and $Settings.ExcludedLdPlayerIds -notcontains [int]$_}|ForEach-Object{[int]$_}|Sort-Object -Unique)
            if(-not $ids.Count){throw 'No non-excluded emulator is available to renew.'}
            $journal=ConvertFrom-Json (ConvertTo-Json -Depth 8 @{Version=1;Kind='EmulatorRenewal';Token=[guid]::NewGuid().ToString('N');InstallPath=[IO.Path]::GetFullPath($Settings.LdPlayerInstallPath);Phase='Working';Rows=@($ids|ForEach-Object{@{Id=$_;Phase='Pending'}})})
            [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($state))|Out-Null;Write-TemplateStageManifest $state $journal
        }
        foreach($row in @($journal.Rows)){
            if(-not $inventory.ContainsKey([int]$row.Id) -or $Settings.ExcludedLdPlayerIds -contains [int]$row.Id){throw 'The renewal list changed. Restore the original emulator list/exclusions to resume; all unfinished transfers were kept.'}
        }
        $work=Join-Path ([IO.Path]::GetDirectoryName($state)) ('renewal-'+$journal.Token);[IO.Directory]::CreateDirectory($work)|Out-Null;Protect-DiskBackupDirectory $work
        if(-not @($journal.Rows|Where-Object Phase -CNE 'Completed').Count){Remove-LauncherRenewalDirectory $work ([IO.Path]::GetDirectoryName($state));$journal.Phase='Completed';Write-TemplateStageManifest $state $journal;return @{Count=@($journal.Rows).Count}}
        $template=$null
        if(@($journal.Rows|Where-Object{$_.Phase -notin @('Verified','Completed')}).Count){
            $template=Initialize-LauncherRenewalTemplate $Settings $work $StopPath $journal.Token
            foreach($name in @('data.vmdk','sdcard.vmdk','template.config','template.vbox','template.json')){$locks.Add([IO.File]::Open((Join-Path $template.Directory $name),'Open','Read','Read'))}
        }
        foreach($row in @($journal.Rows)){Invoke-LauncherRenewalOne $Settings $journal $row $template $work $state $StopPath}
        foreach($handle in $locks){$handle.Dispose()};$locks.Clear()
        Remove-LauncherRenewalDirectory $work ([IO.Path]::GetDirectoryName($state));$journal.Phase='Completed';Write-TemplateStageManifest $state $journal
        return @{Count=@($journal.Rows).Count}
    }finally{foreach($handle in $locks){$handle.Dispose()};for($i=$mutexes.Count-1;$i -ge 0;$i--){if($held[$i]){$mutexes[$i].ReleaseMutex()};$mutexes[$i].Dispose()}}
}
function Set-LauncherRenewalFile {
    param([string]$Source,[string]$Target)
    if([IO.File]::Exists($Target)){[IO.File]::Replace($Source,$Target,[NullString]::Value)}else{[IO.File]::Move($Source,$Target)}
}
function Assert-LauncherRenewalFinished {
    param($Settings)
    $journal=Read-LauncherRenewal $Settings
    if($journal -and $journal.Phase -cne 'Completed'){throw 'Emulator renewal is unfinished. Use Renew all emulators to resume before starting other operations.'}
}
function Update-LauncherPiaCaptureToggle {
    if(-not $Ui.PiaCaptureCurrent -or [datetime]::UtcNow -lt $Ui.PiaCaptureRefreshAt){return}
    $Ui.LoadingPiaCapture=$true
    try{
        $settings=@{ConfigFilePath=$Ui.ConfigPath};$count=@(Get-LauncherPiaCaptureRequests $settings).Count
        $Ui.PiaCaptureCurrent.Checked=($count -gt 0)
        $Ui.PiaCaptureCurrent.Text=if($count){'Save current VPN ('+$count+' pending)'}else{'Save current VPN location'}
        $Ui.PiaCaptureError=$null
    }catch{$message=$_.Exception.GetBaseException().Message;if($Ui.PiaCaptureError -cne $message){Add-LauncherUiLog ($message+"`r`n");$Ui.PiaCaptureError=$message}}
    finally{$Ui.LoadingPiaCapture=$false;$Ui.PiaCaptureRefreshAt=[datetime]::UtcNow.AddSeconds(3)}
}
function Get-LauncherPiaCaptureRequests {
    param($Settings=$Config)
    $directory=[IO.Path]::GetDirectoryName((Get-LauncherPiaCapturePath $Settings 0))
    if(-not [IO.Directory]::Exists($directory)){return @()}
    foreach($file in @(Get-ChildItem -LiteralPath $directory -Filter '*.json' -File)){
        $id=0;if($file.BaseName -cnotmatch '^(?:0|[1-9][0-9]*)$' -or -not [int]::TryParse($file.BaseName,[ref]$id)){throw 'An invalid save-current-VPN flag was kept for inspection.'}
        Read-LauncherPiaCaptureRequest $Settings $id
    }
}
function Invoke-LauncherCaptureCurrentPia {
    param($Request)
    Assert-PoolSetupTurn
    try{
        $cache=Read-LauncherPiaGroups $Config
        if(-not $cache){throw 'Refresh the PIA country list before saving the connected location.'}
        $catalog=@($cache.Groups|ForEach-Object{$_.Locations})
        if(-not (Test-LauncherPiaSavedVpnConnected)){throw 'No connected VPN was found. Connect PIA, then retry; the save flag remains pending.'}
        Open-LauncherPia
        $deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.PiaProtectedTimeout)
        $null=Wait-LauncherPiaColor {param($screen)(Get-LauncherPiaColor $screen) -ceq 'Green'} $deadline 'waiting for the current VPN to be connected'
        Initialize-LauncherPiaReader
        $location=Get-LauncherPiaCurrentLocation (Get-LauncherPiaUi ((Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout))) $catalog
        if(-not (Test-LauncherPiaInternet)){throw 'The current VPN failed its Google ping check. Its save flag remains pending.'}
        $ip=Get-LauncherPiaPublicIp
        $confirmed=Get-LauncherPiaCurrentLocation (Get-LauncherPiaUi ((Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout))) $catalog
        $color=Get-LauncherPiaVisualUi ((Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout))
        if($confirmed.Id -cne $location.Id -or (Get-LauncherPiaColor $color) -cne 'Green'){throw 'PIA changed location or disconnected during capture. Its save flag remains pending.'}
        $script:PiaSelectedLocationId=[string]$location.Id;$Config.PiaAllLocations=$catalog
        if(-not (Save-LauncherPiaSuccessfulAssignment $location.Name $ip -CaptureToken ([string]$Request.Token))){throw 'The current VPN location or public IP is assigned to another emulator. Its save flag remains pending.'}
        $script:VpnVerifiedBoot=$script:AppDataBootIdentity;$script:PiaVerifiedGroup=$Config.PiaServerGroup;$script:VpnConnectionFailureCount=0
        Write-FlowStatus ('Current VPN saved: '+$location.Name+'.') -Key PiaCaptureCurrent -Emulator
        Hide-LauncherPia
    }catch [System.Management.Automation.PipelineStoppedException]{throw}
    catch [OperationCanceledException]{throw}
    catch{
        Write-FlowStatus ('Save current VPN pending: '+$_.Exception.GetBaseException().Message) -Key PiaCaptureCurrent -Emulator
        $waiting=[OperationCanceledException]::new('Waiting to save the current connected VPN location.');$waiting.Data['PoolNeedsSetup']=$true;throw $waiting
    }
}
function Get-LauncherPiaCurrentLocation {
    param([xml]$Screen,$Catalog)
    $pickers=@($Screen.SelectNodes('//node')|Where-Object{
        $_.GetAttribute('resource-id').EndsWith(':ConnectionScreen:VpnLocationPicker') -and $_.GetAttribute('package') -ceq 'com.privateinternetaccess.android' -and $_.GetAttribute('visible') -ceq 'true'
    })
    if($pickers.Count -ne 1){throw 'The PIA main-screen location selector is not readable yet.'}
    $texts=@(foreach($node in @($pickers[0])+@($pickers[0].SelectNodes('.//node'))){
        if($node.GetAttribute('package') -ceq 'com.privateinternetaccess.android' -and $node.GetAttribute('visible') -ceq 'true'){
            foreach($field in @('text','content-desc')){$value=$node.GetAttribute($field).Trim();if($value){$value}}
        }
    })
    $matches=@($Catalog|Where-Object{$texts -ccontains [string]$_.Name}|Sort-Object Id -Unique)
    if($matches.Count -ne 1){throw 'The current PIA location does not uniquely match the cached server list. Its flag was kept.'}
    return $matches[0]
}
function Set-LauncherPiaCaptureRequests {
    param($Settings,[bool]$Enabled)
    $directory=Get-LauncherConfigRoot $Settings.ConfigFilePath;$paths=Get-LauncherRunPaths $directory
    $mutex=[Threading.Mutex]::new($false,$paths.MutexName);$held=$false;$assignmentLock=$null
    try{
        try{$held=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$held=$true}
        if(-not $held){throw 'Stop the tool before changing save-current-VPN flags.'}
        $assignmentLock=Enter-LauncherPiaAssignmentLock $Settings
        if(-not $Enabled){
            $pending=@(Get-LauncherPiaCaptureRequests $Settings)
            foreach($record in $pending){[IO.File]::Delete((Get-LauncherPiaCapturePath $Settings ([int]$record.EmulatorId)))}
            return 0
        }
        $excluded=@(foreach($entry in @($Settings.ExcludedLdPlayerIds)){foreach($part in ([string]$entry -split ',')){if($part.Trim()){$id=0;if(-not [int]::TryParse($part.Trim(),[ref]$id) -or $id -lt 0){throw 'Check ExcludedLdPlayerIds.'};$id}}})
        $inventory=Get-BootInventory $Settings
        $ids=@($inventory.Keys|Where-Object{$excluded -notcontains [int]$_}|ForEach-Object{[int]$_}|Sort-Object)
        if(-not $ids.Count){throw 'No non-excluded emulator is available to save its current VPN location.'}
        foreach($id in $ids){
            if(Read-LauncherPiaCaptureRequest $Settings $id){continue}
            $path=Get-LauncherPiaCapturePath $Settings $id;[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))|Out-Null
            Write-TemplateStageManifest $path @{Version=1;EmulatorId=$id;Token=[guid]::NewGuid().ToString('N');CreatedUtc=[datetime]::UtcNow.ToString('o')}
            $null=Read-LauncherPiaCaptureRequest $Settings $id
        }
        return $ids.Count
    }finally{if($assignmentLock){$assignmentLock.ReleaseMutex();$assignmentLock.Dispose()};if($held){$mutex.ReleaseMutex()};$mutex.Dispose()}
}
function Read-LauncherPiaCaptureRequest {
    param($Settings=$Config,[int]$Id=$InstanceIndex)
    $path=Get-LauncherPiaCapturePath $Settings $Id
    if(-not [IO.File]::Exists($path)){return $null}
    try{
        if(([IO.FileInfo]$path).Length -gt 4096){throw 'Oversized flag.'}
        $record=ConvertFrom-Json ([IO.File]::ReadAllText($path))
        if($record.Version -ne 1 -or $record.EmulatorId -ne $Id -or $record.Token -cnotmatch '^[a-f0-9]{32}$'){throw 'Invalid flag.'}
        return $record
    }catch{throw "LDPlayer $Id has an invalid save-current-VPN flag. It was kept for inspection."}
}
function Initialize-LauncherPiaCaptureToggle {
    if($Ui.PiaCaptureCurrent){return}
    $control=[Windows.Forms.CheckBox]::new();$control.Text='Save current VPN location';$control.ForeColor=[Drawing.Color]::FromArgb(215,225,238);$control.AutoSize=$false;$control.Size=[Drawing.Size]::new(220,30);$control.AccessibleName='Save each emulator current connected VPN as its assigned location';$Ui.PiaCaptureCurrent=$control
    $control.Add_CheckedChanged({
        if($Ui.LoadingPiaCapture){return}
        try{
            if((Test-LauncherRunning $Ui.Directory) -or $Ui.ForceClosePending -or $Ui.ForceCloseTask -or $Ui.ExportTask -or $Ui.ImportTask -or $Ui.AccountFormTask){throw 'Stop the tool and wait for the current operation before changing VPN capture flags.'}
            $settings=Get-LauncherRuntimeSettings $Ui.ConfigPath;$settings.ConfigFilePath=$Ui.ConfigPath
            $values=Read-LauncherUiConfig $Ui.ConfigPath;$settings.ExcludedLdPlayerIds=$values.ExcludedLdPlayerIds
            $count=Set-LauncherPiaCaptureRequests $settings ([bool]$Ui.PiaCaptureCurrent.Checked)
            Add-LauncherUiLog ($(if($Ui.PiaCaptureCurrent.Checked){"Save current VPN queued for $count non-excluded emulator(s). Start the tool to capture them; flags remain until verified."}else{'Pending save-current-VPN flags cancelled. Assigned locations were kept.'})+"`r`n")
        }catch{
            $message=$_.Exception.GetBaseException().Message;Add-LauncherUiLog ($message+"`r`n");Show-LauncherAppDataNotice $message 'Save current VPN' -Failure
        }
        $Ui.PiaCaptureRefreshAt=[datetime]::MinValue;Update-LauncherPiaCaptureToggle
    })
}
function Get-LauncherPiaCapturePath {
    param($Settings=$Config,[int]$Id=$InstanceIndex)
    if($Id -lt 0){throw 'Invalid emulator ID for VPN capture.'}
    return (Join-Path (Get-DiskBackupRoot $Settings) ('vpn-assignments/capture-current/'+$Id+'.json'))
}
function Test-LauncherNativeBackup {
    param($Backup)
    return ($Backup -and $Backup.Manifest.Kind -ceq 'NativeInstanceBackup' -and [int]$Backup.Manifest.Version -eq 5)
}
function Get-LauncherLegacySessionBackupBytes {
    param($Entry)
    $size=0L;foreach($app in $Entry.Manifest.Apps.PSObject.Properties){foreach($file in @(Get-LauncherSessionBackupFilePlan $Entry $app.Name|Where-Object Kind -eq 'File')){$size+=$file.Length}};return $size
}
function Invoke-LauncherNativeArchiveCommand {
    param($Settings,[ValidateSet('backup','restore')][string]$Action,[int]$Id,[string]$Archive,[string]$Work,[string]$StopPath)
    if($Id -lt 0 -or ($Action -eq 'restore' -and $Id -le 0)){throw 'Invalid native instance operation ID.'}
    $console=if($Settings.LdConsolePath){$Settings.LdConsolePath}else{Join-Path $Settings.LdPlayerInstallPath 'ldconsole.exe'}
    $result=Invoke-LauncherOfflineTool $console @($Action,'--index',"$Id",'--file',$Archive) $Work $StopPath 900
    if($result.ExitCode){throw ("LDPlayer $Action failed for instance $Id (exit $($result.ExitCode)). "+$result.Error.Trim())}
    return $result
}
function New-LauncherCachedRestorationPlan {
    param($Settings,[int]$Id,$Cache,[string]$VmFile,[string]$ConfigFile,[string]$Attempt)
    if($Id -le 0 -or $Attempt -cnotmatch '^[a-f0-9]{32}$'){throw 'Invalid instance restoration identity.'}
    $cachedConfig=ConvertFrom-Json ([IO.File]::ReadAllText((Join-Path $Cache.Directory 'template.config')));$identity=Get-LauncherRecoveryIdentity $Settings $Id $cachedConfig -KeepTemplateMac
    $configuration=if($ConfigFile -and [IO.File]::Exists($ConfigFile)){ConvertFrom-Json ([IO.File]::ReadAllText($ConfigFile))}else{$cachedConfig}
    foreach($key in $identity.ConfigValues.Keys){$configuration|Add-Member NoteProperty $key $identity.ConfigValues[$key] -Force}
    $configuration|Add-Member NoteProperty 'basicSettings.rootMode' $false -Force;$configuration|Add-Member NoteProperty 'basicSettings.autoRun' $false -Force;$configuration|Add-Member NoteProperty 'statusSettings.playerName' "LDPlayer-$Id" -Force
    $sourceVm=if($VmFile -and [IO.File]::Exists($VmFile)){$VmFile}else{Join-Path $Cache.Directory 'template.vbox'};$xml=[xml]::new();$xml.XmlResolver=$null;$xml.PreserveWhitespace=$true;$xml.Load($sourceVm);$machine=$xml.SelectSingleNode('//*[local-name()="Machine"]');if(-not $machine){throw 'The restored VM registration is invalid.'}
    $oldName=[string]$machine.name
    $dataUuid=[guid]::NewGuid().ToString();$sdUuid=[guid]::NewGuid().ToString();$vmUuid=[guid]::NewGuid().ToString();$machine.SetAttribute('name',"leidian$Id");$machine.SetAttribute('uuid',"{$vmUuid}")
    foreach($disk in $xml.SelectNodes('//*[local-name()="HardDisk"]')){$name=[IO.Path]::GetFileName([string]$disk.location);if($name -in @('data.vmdk','sdcard.vmdk')){$old=$disk.uuid.Trim('{}');$uuid=if($name -ceq 'data.vmdk'){$dataUuid}else{$sdUuid};$disk.SetAttribute('uuid',"{$uuid}");$disk.SetAttribute('location',$name);foreach($image in $xml.SelectNodes('//*[local-name()="Image"]')){if($image.uuid.Trim('{}') -ieq $old){$image.SetAttribute('uuid',"{$uuid}")}}}elseif($disk.type -ceq 'Readonly'){$disk.SetAttribute('location',(Join-Path $Settings.LdPlayerInstallPath 'system.vmdk'))}else{throw 'The native backup references an unsupported disk.'}}
    $cachedVm=[xml][IO.File]::ReadAllText((Join-Path $Cache.Directory 'template.vbox'));$adapterMacs=@{};foreach($adapter in $machine.SelectNodes('.//*[local-name()="Adapter"]')){$slot=[string]$adapter.slot;$cachedAdapter=$cachedVm.SelectSingleNode('//*[local-name()="Adapter" and @slot="'+$slot+'"]');$mac=if($cachedAdapter){[string]$cachedAdapter.MACAddress}else{$identity.Mac};if($mac -notmatch '^[A-Fa-f0-9]{12}$'){throw 'The cached VM adapter MAC is invalid.'};$adapter.SetAttribute('MACAddress',$mac);$adapterMacs[$slot]=$mac}
    $vmText=$xml.OuterXml;if($oldName -match '^leidian\d+$'){$vmText=$vmText -replace ([regex]::Escape($oldName)+'(?=[\\/."\s]|$)'),("leidian$Id")}
    return @{Id=$Id;VmUuid=$vmUuid;DataUuid=$dataUuid;SdUuid=$sdUuid;Identity=$identity;AdapterMacs=$adapterMacs;VmText=$vmText;ConfigText=($configuration|ConvertTo-Json -Depth 40);IdentityFiles=@();CacheToken=$Cache.Token;Attempt=$Attempt}
}
function Get-LauncherLegacySessionBackupEntry {
    param($Settings=$Config,[int]$Id=$InstanceIndex,[switch]$Verify,[switch]$RequireHashes)
    $root=Get-DiskBackupRoot $Settings;$directory=Join-Path $root "$Id";Assert-LauncherManagedPath $directory $root
    $manifest=Join-Path $directory 'manifest.json';if(-not [IO.File]::Exists($manifest)){return $null}
    $entry=ConvertFrom-Json ([IO.File]::ReadAllText($manifest));if($entry.Kind -cne 'SessionFilesBackup' -or $entry.Version -notin @(2,3,4)){return $null}
    if($entry.OwnerId -ne $Id -or $Id -le 0){throw "Backup $Id has invalid ownership."}
    $backup=@{Directory=$directory;Manifest=$entry}
    if($entry.Version -eq 4 -and -not (Test-LauncherExpandedSessionBackup $backup)){throw 'Unsupported expanded app-data backup profile.'}
    $packages=if(@($Settings.GamePackages).Count){@($Settings.GamePackages)}else{@($entry.Packages)}
    foreach($package in $packages){
        if($package -notmatch '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$'){throw 'Invalid backup app package.'}
        $app=$entry.Apps.$package;if(-not $app){return $null}
        $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $plan=@(Get-LauncherSessionBackupFilePlan $backup $package);if($plan.Count -gt 20000){throw 'App-data backup exceeds the targeted-entry limit.'}
        foreach($item in $plan){
            if(-not $seen.Add($item.RelativePath)){throw 'A saved app-data path is duplicated.'}
            if($item.Mode -lt 0 -or $item.Mode -gt 4095){throw 'Invalid app-data permissions.'}
            if($item.Kind -eq 'Link'){Assert-LauncherSessionRelativePath $item.Link;continue}
            if($item.Kind -ne 'File'){continue}
            $file=Join-Path $directory "$package/$($item.BackupName)";Assert-LauncherManagedPath $file $directory
            if($item.Length -lt 0 -or $item.Sha256 -notmatch '^[A-Fa-f0-9]{64}$' -or -not [IO.File]::Exists($file)){return $null}
            if(([IO.FileInfo]$file).Length -ne $item.Length){throw "Backup $Id / $package contains an incomplete file."}
            if(($Verify -or $RequireHashes) -and (Get-FileHash -LiteralPath $file).Hash -ine $item.Sha256){throw "Backup $Id / $package failed file verification."}
        }
        if(Test-LauncherCurrentSessionBackup $backup){
            $excluded=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            if(@($app.ExcludedAssets).Count -gt 20000){throw 'Too many saved asset proofs.'}
            foreach($proof in @($app.ExcludedAssets)){
                if(-not $proof){continue};$path=[string]$proof.RelativePath;Assert-LauncherSessionRelativePath $path
                if(-not (Test-LauncherSessionAssetPath $path) -or -not $excluded.Add($path) -or $seen.Contains($path) -or [long]$proof.Length -le 0 -or $proof.Sha256 -notmatch '^[A-Fa-f0-9]{64}$'){throw 'Invalid or conflicting saved asset proof.'}
            }
        }
        foreach($name in Get-LauncherSessionFileNames){
            $record=$app.Files.$name;if(-not $record -or $record.Length -le 0){return $null}
            $file=Get-LauncherSessionCoreBackupPath $backup $package $name
            if(-not [IO.File]::Exists($file) -or ([IO.FileInfo]$file).Length -ne $record.Length){return $null}
            if($entry.Version -eq 4){$core=@($plan|Where-Object{$_.Kind -eq 'File' -and $_.RelativePath -ceq (Get-LauncherSessionRelativePath $name)});if($core.Count -ne 1 -or $core[0].BackupName -cne $record.BackupName -or $core[0].Sha256 -ine $record.Sha256){throw 'Expanded backup core-file mapping is inconsistent.'}}
        }
    }
    return $backup
}
function Get-LauncherIdentityCacheRoot {
    param($Settings)
    $root=if($Settings.RestoreStateDirectory){$Settings.RestoreStateDirectory}else{Join-Path (Get-LauncherConfigRoot $Settings.ConfigFilePath) 'restore'}
    return (Join-Path $root 'template0-cache')
}
function Close-LauncherBackupInstance {
    param($Settings,[int]$Id)
    if($Id -le 0 -or $Settings.ExcludedLdPlayerIds -contains $Id){throw 'The backup target is excluded or invalid.'}
    Close-InstanceForRestoration -OldId $Id -Settings $Settings
    Assert-LauncherBackupInstanceClosed $Settings $Id
}
function Get-LauncherNativeSessionFingerprints {
    param($Settings,[string]$Data,[string]$Work)
    $accounts=Read-OfflineBackupAccounts $Data $Settings.GamePackages $Work;$fingerprints=@{}
    try{foreach($package in $Settings.GamePackages){
        $account=$accounts[$package]
        if(-not $account -or @($account.Missing).Count -or [string]::IsNullOrEmpty([string]$account.Session)){throw "Login/account data is missing for $package."}
        $fingerprints[$package]=@{Profile=$account.Profile;SessionHash=[LauncherSessionFiles]::Hash([Text.Encoding]::UTF8.GetBytes([string]$account.Session))}
    };return $fingerprints}
    finally{foreach($package in $Settings.GamePackages){if($accounts[$package]){$accounts[$package].Session=$null}}}
}
function Get-LauncherNativeArchiveTool {
    param($Settings)
    $tool=Join-Path $Settings.LdPlayerInstallPath '7za.exe';if(-not [IO.File]::Exists($tool)){throw 'LDPlayer 7za.exe is missing. Repair the LDPlayer installation.'};return $tool
}
function Test-LauncherNativeArchiveSessions {
    param($Settings,$Backup,[string]$Work)
    $stop=[string]$Settings.StopFilePath;$layout=Assert-LauncherNativeArchive $Settings $Backup.ArchivePath $Work $stop
    if($layout.DataOffset -ge 0){
        Initialize-OfflineDiskNative;$disk=[LauncherOfflineDisk]::new($Backup.ArchivePath,[long]$layout.DataOffset,[long]$layout.DataLength)
        try{foreach($package in $Settings.GamePackages){
            $entries=[Collections.Generic.List[LauncherImportEntry]]::new()
            foreach($file in @($Backup.Manifest.Apps.$package.CoreProof)){$entry=[LauncherImportEntry]::new();$entry.Path='data/'+$package+'/'+$file.RelativePath;$entry.Type='0';$entry.Mode=$file.Mode;$entry.Uid=$file.Uid;$entry.Gid=$file.Gid;$entry.Size=$file.Length;$entry.Hash=$file.Sha256;$entries.Add($entry)}
            $owners=$disk.ImportOwners($package);$disk.VerifyImported($entries.ToArray(),$package,$owners[0],$owners[1],$stop)
        }}finally{$disk.Dispose()}
    }else{
        $check=Join-Path $Work ('.session-recovery-'+[guid]::NewGuid().ToString('N'));[IO.Directory]::CreateDirectory($check)|Out-Null;Protect-DiskBackupDirectory $check
        try{
            $result=Invoke-LauncherOfflineTool (Get-LauncherNativeArchiveTool $Settings) @('e','-y',('-o'+$check),'--',$Backup.ArchivePath,'data.vmdk') $Work $stop 900
            if($result.ExitCode){throw 'The saved archive could not be extracted for session verification.'}
            Test-LauncherNativeRestoredAccounts $Settings (Join-Path $check 'data.vmdk') $Backup $check
        }finally{Remove-LauncherSessionRecoveryStage $check $Work}
    }
}
function Assert-LauncherNativeArchive {
    param($Settings,[string]$Archive,[string]$Work,[string]$StopPath)
    if(-not [IO.File]::Exists($Archive) -or ([IO.FileInfo]$Archive).Length -lt 32){throw 'The native instance backup is missing or incomplete.'}
    $result=Invoke-LauncherOfflineTool (Get-LauncherNativeArchiveTool $Settings) @('l','-slt','--',$Archive) $Work $StopPath 120
    if($result.ExitCode){throw 'The native backup archive header is invalid or incomplete.'}
    foreach($name in @('data.vmdk','sdcard.vmdk','leidian.config')){if($result.Output -cnotmatch ('(?m)^Path = '+[regex]::Escape($name)+'\r?$')){throw ('Native backup has no '+$name+'.')}}
    $entries=@($result.Output -split '\r?\n\r?\n'|Where-Object{$_ -match '(?m)^Path = data\.vmdk\r?$'});$offset=-1L;$length=0L
    if($entries.Count -eq 1 -and $entries[0] -match '(?m)^Method = Copy\r?$' -and $entries[0] -match '(?m)^Block = 0\r?$' -and $entries[0] -match '(?m)^Size = (\d+)\r?$'){$length=[long]$Matches[1];$stream=[IO.File]::Open($Archive,'Open','Read','Read');try{$null=$stream.Seek(32,[IO.SeekOrigin]::Begin);$magic=[byte[]]::new(4);$null=$stream.Read($magic,0,4);if([Text.Encoding]::ASCII.GetString($magic) -ceq 'KDMV' -and $length -le $stream.Length-32){$offset=32}}finally{$stream.Dispose()}}
    return @{DataOffset=$offset;DataLength=$length}
}
function Save-LauncherExportSessionBackup {
    param($Settings,[int]$Id,$Sources,$Accounts)
    if($Id -le 0){throw 'Template 0 is not an account backup target.'}
    foreach($package in $Settings.GamePackages){if(-not $Accounts[$package] -or @($Accounts[$package].Missing).Count){throw 'App-data backup preflight has not passed.'}}
    Assert-AllBackupEmulatorsClosed $Settings
    $existing=Get-LauncherLegacySessionBackupEntry $Settings $Id -Verify;if(Test-LauncherCurrentSessionBackup $existing){Remove-LauncherLegacyBackupFiles $Settings $Id;return}
    $root=Get-DiskBackupRoot $Settings;[IO.Directory]::CreateDirectory($root)|Out-Null;Protect-DiskBackupDirectory $root
    $token=[guid]::NewGuid().ToString('N');$generation='g-'+$token;$target=Join-Path $root "$Id";$stage=Join-Path $root ('.s-'+$Id+'-'+$token.Substring(0,12))
    foreach($path in @($target,$stage)){Assert-LauncherManagedPath $path $root};[IO.Directory]::CreateDirectory($stage)|Out-Null;Protect-DiskBackupDirectory $stage
    $disk=$null;$apps=@{};$policy=$null;$sourceInfo=[IO.FileInfo]$Sources['data.vmdk'];$sourceLength=$sourceInfo.Length;$sourceTicks=$sourceInfo.LastWriteTimeUtc.Ticks
    try{
        Initialize-OfflineDiskNative;$disk=if($Sources.ContainsKey('NativeDataOffset') -and [long]$Sources.NativeDataOffset -ge 0){[LauncherOfflineDisk]::new($Sources['data.vmdk'],[long]$Sources.NativeDataOffset,[long]$Sources.NativeDataLength)}else{[LauncherOfflineDisk]::new($Sources['data.vmdk'])}
        foreach($package in $Settings.GamePackages){
            Write-Host "LDPlayer $Id / $package : saving app data and checking asset contents..."
            $folder=Join-Path $stage "$package/$generation";[IO.Directory]::CreateDirectory($folder)|Out-Null;$prefix='data/'+$package
            $cookie=$disk.TryRead($prefix+'/app_webview/Default/Cookies');if($null -eq $cookie){throw "LDPlayer $Id / $package : cookie database missing."}
            $saved=[LauncherSessionFiles]::ConsolidateCookies($cookie,$disk.TryRead($prefix+'/app_webview/Default/Cookies-wal'),$disk.TryRead($prefix+'/app_webview/Default/Cookies-journal'),(Join-Path $folder 'Cookies'))
            if($saved -cne $Accounts[$package].Session){throw 'The saved login session differs from preflight.'}
            $policy=New-LauncherStrictAssetPolicy $Settings $saved
            $entries=[Collections.Generic.List[object]]::new();$excluded=[Collections.Generic.List[object]]::new();$core=@{};$index=0
            try{$tree=@($disk.SessionTree($package))}catch{throw ("LDPlayer $Id / $package : app-data scan failed. "+$_.Exception.GetBaseException().Message)}
            foreach($item in $tree){
                if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while saving app data.')}
                $path=[string]$item.Path
                if($item.Kind -in @('Socket','Fifo')){Write-Host ("LDPlayer $Id / $package : skipped runtime "+$item.Kind+" at /data/$package/$path");continue}
                try{Assert-LauncherSessionRelativePath $path}catch{throw "LDPlayer $Id / $package : unsafe backup path /data/$package/$path"}
                if($path -cmatch '^app_webview/Default/Cookies-(?:wal|shm|journal)$'){continue}
                if($path -ceq 'shared_prefs/pref.xml' -and -not $disk.ImportPathExists($prefix+'/shared_prefs/prefs.xml')){$path='shared_prefs/prefs.xml'}
                $entry=@{RelativePath=$path;Kind=$item.Kind;Mode=$item.Mode;Length=0L;Sha256='';BackupName='';Link=$item.Link}
                if($item.Kind -eq 'Link'){Assert-LauncherSessionRelativePath $item.Link}
                if($item.Kind -eq 'File'){
                    $name=if($path -ceq 'app_webview/Default/Cookies'){'Cookies'}elseif($path -ceq 'shared_prefs/prefs.xml'){'prefs.xml'}elseif($path -ceq 'files/appData/LocalStorage/appStorage.json'){'appStorage.json'}else{'f'+($index++).ToString('D6')+'.bin'}
                    $file=Join-Path $folder $name
                    $expectedHash='';if($name -cne 'Cookies'){try{$expectedHash=$disk.SaveSessionTreeFile($prefix+'/'+$item.Path,$file,[string]$Settings.StopFilePath)}catch{if(Test-FlowStopRequested){throw};throw ("LDPlayer $Id / $package : could not save /data/$package/$path. "+$_.Exception.GetBaseException().Message)}}
                    if($policy.IsAsset($path,$file,$expectedHash)){$excluded.Add(@{RelativePath=$path;Length=$item.Length;Sha256=$expectedHash});[IO.File]::Delete($file);continue}
                    $entry.BackupName=$generation+'/'+$name;$entry.Length=([IO.FileInfo]$file).Length;$entry.Sha256=if($expectedHash){$expectedHash}else{(Get-FileHash -LiteralPath $file).Hash}
                    if($name -in (Get-LauncherSessionFileNames)){$core[$name]=@{BackupName=$entry.BackupName;Length=$entry.Length;Sha256=$entry.Sha256}}
                }
                $entries.Add($entry)
            }
            foreach($name in Get-LauncherSessionFileNames){if(-not $core[$name] -or $core[$name].Length -le 0){throw "LDPlayer $Id / $package : $name missing."}}
            if($entries.Count -gt 20000){throw 'App-data backup exceeds the targeted-entry limit.'}
            $apps[$package]=@{Files=$core;Entries=$entries.ToArray();ExcludedAssets=$excluded.ToArray();Profile=$Accounts[$package].Profile}
            $policy.Configure('','','');$policy=$null
        }
        $sourceAfter=[IO.FileInfo]$Sources['data.vmdk'];if($sourceAfter.Length -ne $sourceLength -or $sourceAfter.LastWriteTimeUtc.Ticks -ne $sourceTicks){throw 'Source disk changed during app-data backup.'}
        $disk.Dispose();$disk=$null
        Assert-AllBackupEmulatorsClosed $Settings
        [IO.Directory]::CreateDirectory($target)|Out-Null;Protect-DiskBackupDirectory $target
        foreach($package in $Settings.GamePackages){$dest=Join-Path $target $package;[IO.Directory]::CreateDirectory($dest)|Out-Null;[IO.Directory]::Move((Join-Path $stage "$package/$generation"),(Join-Path $dest $generation))}
        $manifestPath=Join-Path $target 'manifest.json';$previousManifest=if([IO.File]::Exists($manifestPath)){[IO.File]::ReadAllText($manifestPath)}else{$null}
        try{
            Write-TemplateStageManifest $manifestPath @{Version=4;Kind='SessionFilesBackup';Profile='StrictAssetAppDataV2';OwnerId=$Id;SourceId=$Id;SavedUtc=[datetime]::UtcNow.ToString('o');Packages=@($Settings.GamePackages);Apps=$apps}
            if(-not (Get-LauncherLegacySessionBackupEntry $Settings $Id -Verify)){throw 'Expanded app-data backup did not verify.'}
        }catch{
            $failure=$_
            if($previousManifest){Write-TemplateStageManifest $manifestPath (ConvertFrom-Json $previousManifest)}elseif([IO.File]::Exists($manifestPath)){[IO.File]::Delete($manifestPath)}
            foreach($package in $Settings.GamePackages){$unused=Join-Path $target "$package/$generation";Assert-LauncherManagedPath $unused $root;if([IO.Directory]::Exists($unused)){[IO.Directory]::Delete($unused,$true)}}
            throw $failure
        }
        Remove-LauncherLegacyBackupFiles $Settings $Id
        Write-Host "LDPlayer $Id : app data saved; confirmed model/image assets excluded, uncertain files kept."
    }finally{if($policy){$policy.Configure('','','')};if($disk){$disk.Dispose()};Assert-LauncherManagedPath $stage $root;if([IO.Directory]::Exists($stage)){[IO.Directory]::Delete($stage,$true)}}
}
function Get-LauncherNativeCoreProof {
    param($Disk,[string]$Package)
    foreach($name in Get-LauncherSessionFileNames){
        $relative=Get-LauncherSessionRelativePath $name;$bytes=$Disk.TryRead('data/'+$Package+'/'+$relative)
        if($null -eq $bytes -and $name -ceq 'prefs.xml'){$relative='shared_prefs/pref.xml';$bytes=$Disk.TryRead('data/'+$Package+'/'+$relative)}
        if($null -eq $bytes -or $bytes.Length -eq 0){throw "$Package : $name is missing."}
        $meta=$Disk.TargetedFileMetadata('data/'+$Package+'/'+$relative)
        [pscustomobject]@{RelativePath=$relative;Length=$bytes.LongLength;Sha256=[LauncherSessionFiles]::Hash($bytes);Mode=$meta.Mode;Uid=$meta.Uid;Gid=$meta.Gid}
    }
    foreach($suffix in @('-wal','-journal')){$relative='app_webview/Default/Cookies'+$suffix;$bytes=$Disk.TryRead('data/'+$Package+'/'+$relative);if($null -ne $bytes){$meta=$Disk.TargetedFileMetadata('data/'+$Package+'/'+$relative);[pscustomobject]@{RelativePath=$relative;Length=$bytes.LongLength;Sha256=[LauncherSessionFiles]::Hash($bytes);Mode=$meta.Mode;Uid=$meta.Uid;Gid=$meta.Gid}}}
}
function Test-LauncherNativeRestoredAccounts {
    param($Settings,[string]$Data,$Backup,[string]$Work)
    Initialize-OfflineDiskNative;$disk=[LauncherOfflineDisk]::new($Data)
    try{foreach($package in $Settings.GamePackages){
        $entries=[Collections.Generic.List[LauncherImportEntry]]::new()
        foreach($file in @($Backup.Manifest.Apps.$package.CoreProof)){$entry=[LauncherImportEntry]::new();$entry.Path='data/'+$package+'/'+$file.RelativePath;$entry.Type='0';$entry.Mode=$file.Mode;$entry.Uid=$file.Uid;$entry.Gid=$file.Gid;$entry.Size=$file.Length;$entry.Hash=$file.Sha256;$entries.Add($entry)}
        $owners=$disk.ImportOwners($package);$disk.VerifyImported($entries.ToArray(),$package,$owners[0],$owners[1],[string]$Settings.StopFilePath)
    }}finally{$disk.Dispose()}
    $accounts=Read-OfflineBackupAccounts $Data $Settings.GamePackages $Work
    try{foreach($package in $Settings.GamePackages){if(@($accounts[$package].Missing).Count){throw ("Restored $package has missing login/account data.")};foreach($field in @('userId','username','displayName')){if([string]$accounts[$package].Profile[$field] -cne [string]$Backup.Manifest.Apps.$package.Profile.$field){throw "Restored account differs from the saved native backup for $package."}}}}finally{foreach($package in $Settings.GamePackages){$accounts[$package].Session=$null}}
}
function Get-LauncherRecoveredNativeProof {
    param($Settings,[string]$Data,$Backup,$Before,[string]$Work)
    $after=Get-LauncherNativeSessionFingerprints $Settings $Data $Work
    foreach($package in $Settings.GamePackages){
        if(-not $Before[$package] -or -not $after[$package] -or $after[$package].SessionHash -cne $Before[$package].SessionHash){throw (New-LauncherJournalRecoveryError "Journal replay changed the saved login session for $package. Restoration paused; the original backup is unchanged.")}
        foreach($field in @('userId','username','displayName')){
            if([string]$after[$package].Profile[$field] -cne [string]$Before[$package].Profile[$field] -or [string]$after[$package].Profile[$field] -cne [string]$Backup.Manifest.Apps.$package.Profile.$field){throw (New-LauncherJournalRecoveryError "Journal replay changed saved account field $field for $package. Restoration paused; the original backup is unchanged.")}
        }
    }
    $disk=[LauncherOfflineDisk]::new($Data);$apps=@{};$changed=0
    try{foreach($package in $Settings.GamePackages){
        $proof=@(Get-LauncherNativeCoreProof $disk $package)
        foreach($file in $proof){$previous=@($Backup.Manifest.Apps.$package.CoreProof|Where-Object RelativePath -CEQ $file.RelativePath);if($previous.Count -ne 1 -or $previous[0].Sha256 -cne $file.Sha256 -or $previous[0].Length -ne $file.Length -or $previous[0].Mode -ne $file.Mode -or $previous[0].Uid -ne $file.Uid -or $previous[0].Gid -ne $file.Gid){$changed++}}
        $apps[$package]=@{Profile=$after[$package].Profile;CoreProof=$proof}
    }}finally{$disk.Dispose()}
    $manifest=@{}
    if($Backup.Manifest -is [Collections.IDictionary]){foreach($key in $Backup.Manifest.Keys){$manifest[$key]=$Backup.Manifest[$key]}}
    else{foreach($property in $Backup.Manifest.PSObject.Properties){if($property.MemberType -in @('NoteProperty','Property')){$manifest[$property.Name]=$property.Value}}}
    $manifest.Apps=$apps;$working=@{Directory=$Backup.Directory;ArchivePath=$Backup.ArchivePath;Manifest=$manifest}
    Test-LauncherNativeRestoredAccounts $Settings $Data $working $Work
    if($changed){Write-FlowStatus "Journal replay updated $changed session file(s); account and login session verified unchanged." -Key InstanceRestorationJournal -Emulator}
    return $working
}
function Repair-LauncherRestoredJournal {
    param($Settings,[string]$Data,[string]$Work,[string]$StopPath)
    Assert-LauncherManagedPath $Data $Work
    if([IO.Path]::GetFileName($Work) -cnotmatch '^\.session-recovery-[a-f0-9]{32}$' -or [IO.Path]::GetFullPath($Data) -ine [IO.Path]::GetFullPath((Join-Path $Work 'data.vmdk'))){throw 'Journal recovery is restricted to the owned restoration staging copy.'}
    Initialize-OfflineDiskNative;$disk=[LauncherOfflineDisk]::new($Data)
    try{$state=$disk.FilesystemRecoveryState()}finally{$disk.Dispose()}
    if(-not (Test-LauncherFilesystemRecoveryNeeded $state)){return $false}
    if(($state[0] -band 2) -ne 0){throw (New-LauncherJournalRecoveryError 'The saved filesystem reports errors beyond journal recovery. Restoration is paused; the backup was kept. Cleanly open and close the original instance, then create a new backup.')}
    $tools=Initialize-LauncherOfflineImportTools $Settings $StopPath;$raw=Join-Path $Work 'journal-recovery.ext4';$log=Join-Path $Work 'journal-recovery.log'
    Write-FlowStatus 'Recovering the filesystem journal on the working copy...' -Key InstanceRestorationJournal -Emulator
    try{
        $disk=[LauncherOfflineDisk]::new($Data);try{$disk.CreateEditablePartition($raw,$StopPath)}finally{$disk.Dispose()}
        $result=Invoke-LauncherOfflineTool (Join-Path $tools 'e2fsck.exe') @('-p','-E','journal_only',$raw) $Work $StopPath 300
        [IO.File]::WriteAllText($log,('Journal recovery (exit '+$result.ExitCode+")`r`n"+$result.Output+$result.Error),[Text.UTF8Encoding]::new($false))
        if($result.ExitCode -notin @(0,1,2)){throw (New-LauncherJournalRecoveryError ("Journal recovery could not complete (exit $($result.ExitCode)). Restoration is paused; the backup was kept. Cleanly open and close the original instance, then create a new backup."))}
        if(Test-LauncherFilesystemRecoveryNeeded ([LauncherOfflineDisk]::EditablePartitionRecoveryState($raw))){throw (New-LauncherJournalRecoveryError 'The restored filesystem still needs repair after journal recovery. Restoration is paused; the backup was kept. Cleanly open and close the original instance, then create a new backup.')}
        [LauncherOfflineDisk]::ApplyEditablePartition($Data,$raw,$StopPath)
        $disk=[LauncherOfflineDisk]::new($Data);try{if(Test-LauncherFilesystemRecoveryNeeded ($disk.FilesystemRecoveryState())){throw (New-LauncherJournalRecoveryError 'The recovered filesystem metadata did not verify. The staging copy was not installed.')}}finally{$disk.Dispose()}
        Write-FlowStatus 'Filesystem journal recovered. Continuing targeted checks.' -Key InstanceRestorationJournal -Emulator
        return $true
    }finally{if([IO.File]::Exists($raw)){[IO.File]::Delete($raw)}}
}
function Set-LauncherCachedIdentity {
    param($Settings,[string]$Data,$Cache,[string]$Work,[string]$StopPath)
    Initialize-OfflineDiskNative;$disk=[LauncherOfflineDisk]::new($Data);$rows=[Collections.Generic.List[string]]::new();$entries=[Collections.Generic.List[LauncherImportEntry]]::new();$proofs=[Collections.Generic.List[object]]::new();$locks=[Collections.Generic.List[object]]::new()
    try{foreach($file in @($Cache.Manifest.IdentityFiles)){
        $path=[string]$file.Path;$input=Join-Path $Cache.Directory $file.Name;Assert-LauncherManagedPath $input $Cache.Directory;$locks.Add([IO.File]::Open($input,'Open','Read','Read'))
        $hash=[string]$file.Hash;$length=[long]$file.Length
        if($path -ceq 'system/users/0/settings_ssaid.xml'){
            $moves=@();$xml=[xml]::new();$xml.XmlResolver=$null;$xml.PreserveWhitespace=$true;$xml.Load($input)
            foreach($package in $Settings.GamePackages){$sourceUid=[long]$Cache.Manifest.Owners.$package.Uid;$targetUid=[long]($disk.ImportOwners($package))[0];if($sourceUid -gt 0 -and $sourceUid -ne $targetUid){$node=$xml.SelectSingleNode('//*[local-name()="setting" and @name="'+$sourceUid+'"]');if($node){$clone=$node.CloneNode($true);$clone.SetAttribute('name',[string]$targetUid);$moves+=@{Source=$sourceUid;Target=$targetUid;Node=$clone;Parent=$node.ParentNode}}}}
            if($moves.Count){foreach($move in $moves){foreach($node in @($xml.SelectNodes('//*[local-name()="setting" and (@name="'+$move.Source+'" or @name="'+$move.Target+'") ]'))){$null=$node.ParentNode.RemoveChild($node)}};foreach($move in $moves){$null=$move.Parent.AppendChild($move.Node)};$input=Join-Path $Work 'mapped-scoped-identities.xml';[IO.File]::WriteAllText($input,$xml.OuterXml,[Text.UTF8Encoding]::new($false));$length=([IO.FileInfo]$input).Length;$hash=(Get-FileHash -LiteralPath $input).Hash}
        }
        $meta=$disk.TargetedFileMetadata($path);$rows.Add("S`t/"+$path);$rows.Add("R`t/"+$path);$rows.Add((@('F',('/'+$path),$meta.Mode,$meta.Uid,$meta.Gid,[DateTimeOffset]::UtcNow.ToUnixTimeSeconds(),$input,$hash,$length) -join "`t"))
        $entry=[LauncherImportEntry]::new();$entry.Path=$path;$entry.Type='0';$entry.Mode=$meta.Mode;$entry.Uid=$meta.Uid;$entry.Gid=$meta.Gid;$entry.Size=$length;$entry.Hash=$hash;$entries.Add($entry);$proofs.Add(@{Path=$path;Length=$length;Hash=$hash})
    };$disk.Dispose();$disk=$null
        $tools=Initialize-LauncherTargetedEditor $Settings $StopPath;$ops=Join-Path $Work 'cached-identities.tsv';[IO.File]::WriteAllText($ops,($rows -join "`n")+"`n",[Text.UTF8Encoding]::new($false));$result=Invoke-LauncherOfflineTool $tools.Editor @($tools.Directory,$Data,$ops,$StopPath) $Work $StopPath
        if($result.ExitCode){throw ('Cached identifier editing failed: '+$result.Error.Trim())};$verified=ConvertFrom-Json $result.Output;if([int]$verified.VerifiedInputFiles -ne $entries.Count){throw 'The editor did not verify every cached identity file.'}
        $disk=[LauncherOfflineDisk]::new($Data);$disk.VerifyImported($entries.ToArray(),'cached-identity',0,0,$StopPath);Test-LauncherCopiedAndroidIdentityFiles $disk $proofs.ToArray()
        return $proofs.ToArray()
    }finally{if($disk){$disk.Dispose()};foreach($lock in $locks){$lock.Dispose()}}
}
function Clear-LauncherRestorationPiaRequest {
    param($Settings,[int]$Id)
    $pending=Read-LauncherPiaReconnect $Settings $Id;if(-not $pending){return}
    $held=Enter-LauncherPiaAssignmentLock $Settings
    try{$current=Read-LauncherPiaReconnect $Settings $Id;if($current -and $current.Token -ceq $pending.Token){[IO.File]::Delete((Get-LauncherPiaReconnectPath $Settings $Id))}}finally{if($held){$held.ReleaseMutex();$held.Dispose()}}
}
function Restore-LauncherNativeStageFromArchive {
    param($Settings,$Backup,[string]$Stage)
    $id=[int]$Backup.Manifest.OwnerId
    if($id -le 0){throw 'Invalid archive-copy restoration ID.'}
    $root=Join-Path $Settings.LdPlayerInstallPath "vms/leidian$id";Assert-LauncherManagedPath $Stage $root
    if([IO.Path]::GetFileName($Stage) -cnotmatch '^\.session-recovery-[a-f0-9]{32}$'){throw 'Invalid archive-copy staging directory.'}
    $copy=Join-Path $Stage 'archive-retry';[IO.Directory]::CreateDirectory($copy)|Out-Null;Protect-DiskBackupDirectory $copy
    $result=Invoke-LauncherOfflineTool (Get-LauncherNativeArchiveTool $Settings) @('e','-y',('-o'+$copy),'--',$Backup.ArchivePath,'data.vmdk','leidian.config') $Stage ([string]$Settings.StopFilePath) 900
    if($result.ExitCode){throw 'The verified archive could not be copied into restoration staging.'}
    foreach($name in @('data.vmdk','leidian.config')){if(-not [IO.File]::Exists((Join-Path $copy $name))){throw ('The archive copy did not create '+$name+'.')}}
    Test-LauncherNativeRestoredAccounts $Settings (Join-Path $copy 'data.vmdk') $Backup $copy
    if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before installing the verified archive copy.')}
    foreach($name in @('data.vmdk','leidian.config')){
        $source=Join-Path $copy $name;$destination=Join-Path $Stage $name;Flush-ReplacementFile $source
        if([IO.File]::Exists($destination)){[IO.File]::Replace($source,$destination,[NullString]::Value)}else{[IO.File]::Move($source,$destination)}
    }
    [IO.Directory]::Delete($copy,$false)
}
function New-LauncherJournalRecoveryError {
    param([string]$Message)
    $failure=[IO.InvalidDataException]::new($Message);$failure.Data['RestorationNeedsAttention']=$true;return $failure
}
function Complete-LauncherNativeBackupFilesystem {
    param($Settings,[string]$Archive,[string]$Work,$Apps)
    Assert-LauncherManagedPath $Archive $Work
    $stop=[string]$Settings.StopFilePath;$layout=Assert-LauncherNativeArchive $Settings $Archive $Work $stop
    $stage=Join-Path $Work ('.session-recovery-'+[guid]::NewGuid().ToString('N'));$created=$false
    try{
        if($layout.DataOffset -ge 0){$disk=[LauncherOfflineDisk]::new($Archive,[long]$layout.DataOffset,[long]$layout.DataLength);try{$state=$disk.FilesystemRecoveryState()}finally{$disk.Dispose()};if(-not (Test-LauncherFilesystemRecoveryNeeded $state)){return @{Layout=$layout;Apps=$Apps;Recovered=$false}}}
        [IO.Directory]::CreateDirectory($stage)|Out-Null;Protect-DiskBackupDirectory $stage;$created=$true
        $tool=Get-LauncherNativeArchiveTool $Settings
        $result=Invoke-LauncherOfflineTool $tool @('e','-y',('-o'+$stage),'--',$Archive,'data.vmdk','sdcard.vmdk','leidian.config') $Work $stop 900
        if($result.ExitCode){throw 'The new native backup could not be extracted for its filesystem metadata check.'}
        $data=Join-Path $stage 'data.vmdk';$recovered=Repair-LauncherRestoredJournal $Settings $data $stage $stop
        if(-not $recovered){return @{Layout=$layout;Apps=$Apps;Recovered=$false}}
        $accounts=Read-OfflineBackupAccounts $data $Settings.GamePackages $stage;$updated=@{}
        try{
            $disk=[LauncherOfflineDisk]::new($data)
            try{foreach($package in $Settings.GamePackages){
                if(@($accounts[$package].Missing).Count -or [string]$accounts[$package].Profile.userId -cne [string]$Apps.$package.Profile.userId){throw 'Recovered backup login/account data differs from its preflight. No new backup was published.'}
                $updated[$package]=@{Profile=$accounts[$package].Profile;CoreProof=@(Get-LauncherNativeCoreProof $disk $package)}
            }}finally{$disk.Dispose()}
        }finally{foreach($package in $Settings.GamePackages){$accounts[$package].Session=$null}}
        $replacement=Join-Path $Work 'recovered.ldbk'
        $result=Invoke-LauncherOfflineTool $tool @('a','-t7z','-mx=0','-y','--',$replacement,'data.vmdk','leidian.config','sdcard.vmdk') $stage $stop 900
        if($result.ExitCode){throw 'The recovered native backup archive could not be created.'}
        $checked=Assert-LauncherNativeArchive $Settings $replacement $Work $stop
        if($checked.DataOffset -ge 0){$disk=[LauncherOfflineDisk]::new($replacement,[long]$checked.DataOffset,[long]$checked.DataLength);try{if(Test-LauncherFilesystemRecoveryNeeded ($disk.FilesystemRecoveryState())){throw 'The rebuilt backup still requires filesystem recovery.'}}finally{$disk.Dispose()}}
        Flush-ReplacementFile $replacement;[IO.File]::Replace($replacement,$Archive,[NullString]::Value)
        Write-Host 'New native backup journal recovered; filesystem metadata is ready.'
        return @{Layout=$checked;Apps=$updated;Recovered=$true}
    }finally{if($created -and [IO.Directory]::Exists($stage)){Remove-LauncherSessionRecoveryStage $stage $Work}}
}
function Get-LauncherIdentityCache {
    param($Settings,[string]$Token=$Settings.LauncherIdentityCacheToken,[switch]$Verify)
    $root=Get-LauncherIdentityCacheRoot $Settings
    if(-not $Token -and $Settings.LauncherIdentityCacheToken){$Token=[string]$Settings.LauncherIdentityCacheToken}
    if(-not $Token){$current=Join-Path $root 'current.json';if(-not [IO.File]::Exists($current)){throw 'LDPlayer 0 identifiers and SD card have not been cached. Start the launcher again.'};$Token=[string](ConvertFrom-Json ([IO.File]::ReadAllText($current))).Token}
    if($Token -cnotmatch '^[a-f0-9]{32}$'){throw 'Invalid template cache identity.'};$directory=Join-Path $root ('g-'+$Token);Assert-LauncherManagedPath $directory $root
    $manifestPath=Join-Path $directory 'cache.json';if(-not [IO.File]::Exists($manifestPath)){throw 'The pinned LDPlayer 0 cache is missing. Restoration remains pending.'};$manifest=ConvertFrom-Json ([IO.File]::ReadAllText($manifestPath))
    if($manifest.Version -ne 1 -or $manifest.Kind -cne 'TemplateIdentityCache' -or $manifest.Token -cne $Token -or $manifest.State -cne 'Ready'){throw 'The LDPlayer 0 cache is incomplete.'}
    $seen=@{};foreach($file in @($manifest.Files)){
        if($file.Name -cnotmatch '^(?:template\.config|template\.vbox|sdcard\.vmdk|identity-\d+\.bin)$' -or $file.Sha256 -notmatch '^[A-Fa-f0-9]{64}$'){throw 'Invalid template cache file.'}
        if($seen.ContainsKey([string]$file.Name)){throw 'Duplicate cached template file.'};$seen[[string]$file.Name]=$file
        $path=Join-Path $directory $file.Name;if(-not [IO.File]::Exists($path) -or ([IO.FileInfo]$path).Length -ne [long]$file.Length -or ($Verify -and (Get-FileHash -LiteralPath $path).Hash -ine $file.Sha256)){throw 'A cached template file is missing or changed. Restoration remains pending.'}
    }
    foreach($name in @('template.config','template.vbox','sdcard.vmdk')){if(-not $seen.ContainsKey($name)){throw 'A required template cache file is missing.'}}
    foreach($file in @($manifest.IdentityFiles)){
        if($file.Name -cnotmatch '^identity-\d+\.bin$' -or $file.Path -cnotmatch '^(?:system/users/0/settings_(?:secure|ssaid)\.xml|data/[A-Za-z][A-Za-z0-9_.]*/files/cloneSettings\.json)$' -or -not $seen.ContainsKey([string]$file.Name) -or $file.Hash -ine $seen[[string]$file.Name].Sha256 -or [long]$file.Length -ne [long]$seen[[string]$file.Name].Length){throw 'The cached Android identity mapping is invalid.'}
    }
    return @{Directory=$directory;Manifest=$manifest;Token=$Token;SdPath=(Join-Path $directory 'sdcard.vmdk')}
}
function Get-LauncherPinnedNativeBackup {
    param($Settings,[int]$Id,$Journal)
    if($Journal.BackupManifest){
        $manifest=$Journal.BackupManifest;if($manifest.Kind -cne 'NativeInstanceBackup' -or $manifest.Version -ne 5 -or $manifest.OwnerId -ne $Id -or $manifest.Archive -cnotmatch '^g-[a-f0-9]{32}/instance\.ldbk$'){throw 'Invalid pinned instance backup.'}
        $directory=Join-Path (Get-DiskBackupRoot $Settings) "$Id";$archive=Join-Path $directory $manifest.Archive;Assert-LauncherManagedPath $archive $directory
        if(-not [IO.File]::Exists($archive) -or ([IO.FileInfo]$archive).Length -ne [long]$manifest.ArchiveBytes){throw 'The pinned native backup is missing or incomplete. Restoration remains pending.'}
        return @{Directory=$directory;Manifest=$manifest;ArchivePath=$archive}
    }
    return (Get-DiskBackupEntry $Settings $Id)
}
function Invoke-LauncherLegacyAppDataExport {
    param($Settings,[string]$StopPath)
    $Config=$Settings;Initialize-OfflineDiskNative;Assert-LauncherAppDataInstancesClosed $Settings 'exporting session backups'
    $directory=Get-LauncherConfigRoot $Settings.ConfigFilePath;$paths=Get-LauncherRunPaths $directory;$mutex=[Threading.Mutex]::new($false,$paths.MutexName);$held=$false;$manifest=$null;$stage=''
    try{
        try{$held=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$held=$true};if(-not $held){throw 'Stop the launcher before exporting session backups.'}
        $ids=@(Get-LauncherBackedUpIds $Settings|Where-Object{$Settings.ExcludedLdPlayerIds -notcontains $_}|Sort-Object);if(-not $ids.Count){throw 'No included session backup was found.'}
        foreach($id in $ids){if(-not (Test-LauncherCurrentSessionBackup (Get-DiskBackupEntry $Settings $id -Verify))){throw "Backup $id needs the strict app-data upgrade. Start Games + VPN with its original emulator files available before exporting."}}
        $stage=Join-Path $directory ('app-data-export-'+[DateTime]::Now.ToString('yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N').Substring(0,8));[IO.Directory]::CreateDirectory($stage)|Out-Null;Protect-DiskBackupDirectory $stage
        $manifest=@{Version=3;Kind='EmulatorAppDataExport';Profile='StrictAssetAppDataV2';State='Exporting';StartedUtc=[DateTime]::UtcNow.ToString('o');EmulatorIds=$ids;Packages=@($Settings.GamePackages);Apps=@()};Write-TemplateStageManifest (Join-Path $stage 'export.json') $manifest
        foreach($id in $ids){
            $backup=Get-DiskBackupEntry $Settings $id -Verify
            foreach($package in $Settings.GamePackages){
                if([IO.File]::Exists($StopPath)){throw [OperationCanceledException]::new('Session export stopped.')}
                Assert-LauncherAppDataInstancesClosed $Settings 'exporting session backups'
                $folder=Join-Path $stage "$id\$package";[IO.Directory]::CreateDirectory($folder)|Out-Null;$archive=Join-Path $folder 'app-data.tar'
                $plan=@(Get-LauncherSessionBackupFilePlan $backup $package)
                $entries=[Collections.Generic.List[LauncherImportEntry]]::new();foreach($item in $plan){$e=[LauncherImportEntry]::new();$e.Path=$item.RelativePath;$e.Content=$item.BackupName;$e.Type=if($item.Kind -eq 'Directory'){'5'}elseif($item.Kind -eq 'Link'){'2'}else{'0'};$e.Size=$item.Length;$e.Mode=$item.Mode;$e.Link=$item.Link;$entries.Add($e)}
                $dirs=[LauncherSessionTreeArchive]::Export((Join-Path $backup.Directory $package),$package,$archive,$entries.ToArray(),$StopPath)
                $payload=[long]($plan|Where-Object Kind -eq 'File'|Measure-Object Length -Sum).Sum
                $manifest.Apps+=@{EmulatorId=$id;Package=$package;Archive="$id/$package/app-data.tar";Sha256=(Get-FileHash -LiteralPath $archive).Hash;Files=@($plan|Where-Object Kind -eq 'File').Count;Directories=$dirs;Links=@($plan|Where-Object Kind -eq 'Link').Count;Bytes=$payload;ArchiveBytes=([IO.FileInfo]$archive).Length}
                Write-TemplateStageManifest (Join-Path $stage 'export.json') $manifest
            }
        }
        $manifest.State='Complete';$manifest.CompletedUtc=[DateTime]::UtcNow.ToString('o');Write-TemplateStageManifest (Join-Path $stage 'export.json') $manifest
        return @{Directory=$stage;Emulators=$ids.Count;Apps=($ids.Count*$Settings.GamePackages.Count)}
    }catch{if($manifest){$manifest.State='Incomplete';$manifest.Error=$_.Exception.Message;Write-TemplateStageManifest (Join-Path $stage 'export.json') $manifest};throw}
    finally{if($held){$mutex.ReleaseMutex()};$mutex.Dispose()}
}
function Test-LauncherFilesystemRecoveryNeeded {
    param([long[]]$State)
    if($State.Count -ne 4){throw 'Filesystem recovery metadata is incomplete.'}
    return (($State[0] -band 1) -eq 0 -or ($State[0] -band 2) -ne 0 -or ($State[1] -band 4) -ne 0 -or $State[2] -ne 0 -or ($State[3] -band 65536) -ne 0)
}
function Initialize-LauncherIdentityCache {
    param($Settings)
    $inventory=Get-BootInventory $Settings;$zero=$inventory[0]
    if(-not $zero -or $zero.ProcessId -gt 0 -or $zero.AndroidStarted -or $zero.UiProcessId -gt 0 -or $zero.VmProcessId -gt 0 -or @(Get-InstanceRestorationHostProcesses $Settings 0 @() $inventory).Count){throw 'Close LDPlayer 0 and its background processes before caching its identifiers and SD card.'}
    $template=Get-LauncherTemplateFiles $Settings;$root=Get-LauncherIdentityCacheRoot $Settings;[IO.Directory]::CreateDirectory($root)|Out-Null;Protect-DiskBackupDirectory $root;$token=[guid]::NewGuid().ToString('N');$directory=Join-Path $root ('g-'+$token);[IO.Directory]::CreateDirectory($directory)|Out-Null;Protect-DiskBackupDirectory $directory
    $locks=[Collections.Generic.List[object]]::new();$disk=$null
    try{
        foreach($path in @($template.ConfigFile,$template.VmFile,(Join-Path $template.VmDirectory 'data.vmdk'),(Join-Path $template.VmDirectory 'sdcard.vmdk'))){$locks.Add([IO.File]::Open($path,'Open','Read','Read'))}
        $configuration=ConvertFrom-Json ([IO.File]::ReadAllText($template.ConfigFile));$null=Get-LauncherRecoveryIdentity $Settings 1 $configuration -KeepTemplateMac
        [IO.File]::Copy($template.ConfigFile,(Join-Path $directory 'template.config'));[IO.File]::Copy($template.VmFile,(Join-Path $directory 'template.vbox'));[IO.File]::Copy((Join-Path $template.VmDirectory 'sdcard.vmdk'),(Join-Path $directory 'sdcard.vmdk'));Flush-ReplacementFile (Join-Path $directory 'sdcard.vmdk')
        Initialize-OfflineDiskNative;$disk=[LauncherOfflineDisk]::new((Join-Path $template.VmDirectory 'data.vmdk'));$identities=[Collections.Generic.List[object]]::new();$owners=@{};$index=0
        foreach($package in $Settings.GamePackages){try{$owner=$disk.ImportOwners($package);$owners[$package]=@{Uid=$owner[0];Gid=$owner[1]}}catch{}}
        foreach($path in (@('system/users/0/settings_secure.xml','system/users/0/settings_ssaid.xml')+@($Settings.GamePackages|ForEach-Object{'data/'+$_+'/files/cloneSettings.json'}))){$bytes=$disk.TryRead($path);if($null -eq $bytes){continue};$name='identity-'+($index++)+'.bin';[IO.File]::WriteAllBytes((Join-Path $directory $name),$bytes);$identities.Add(@{Path=$path;Name=$name;Length=$bytes.LongLength;Hash=[LauncherSessionFiles]::Hash($bytes)})}
        $disk.Dispose();$disk=$null;$files=@(Get-ChildItem -LiteralPath $directory -File|ForEach-Object{@{Name=$_.Name;Length=$_.Length;Sha256=(Get-FileHash -LiteralPath $_.FullName).Hash}})
        Write-TemplateStageManifest (Join-Path $directory 'cache.json') @{Version=1;Kind='TemplateIdentityCache';State='Ready';Token=$token;CreatedUtc=[datetime]::UtcNow.ToString('o');Files=$files;IdentityFiles=$identities.ToArray();Owners=$owners;SourceDataUuid=(Get-TemplateDiskDescriptor (Join-Path $template.VmDirectory 'data.vmdk')).Uuid;SourceSdUuid=(Get-TemplateDiskDescriptor (Join-Path $template.VmDirectory 'sdcard.vmdk')).Uuid}
        $null=Get-LauncherIdentityCache $Settings $token -Verify;Write-TemplateStageManifest (Join-Path $root 'current.json') @{Version=1;Token=$token};$Settings.LauncherIdentityCacheToken=$token
        $keep=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal);$null=$keep.Add($token)
        $state=(Get-LauncherRecoveryPaths $Settings).State;if([IO.Directory]::Exists($state)){foreach($pending in Get-ChildItem -LiteralPath $state -File -Filter 'instance-restoration-*.json'){try{$record=ConvertFrom-Json ([IO.File]::ReadAllText($pending.FullName));if($record.Phase -cne 'Completed' -and $record.CacheToken -cmatch '^[a-f0-9]{32}$'){$null=$keep.Add([string]$record.CacheToken)}}catch{throw 'A recovery record is unreadable. Template cache cleanup was stopped.'}}}
        foreach($old in Get-ChildItem -LiteralPath $root -Directory){if($old.Name -cmatch '^g-([a-f0-9]{32})$' -and -not $keep.Contains($Matches[1])){Assert-LauncherManagedPath $old.FullName $root;[IO.Directory]::Delete($old.FullName,$true)}}
        Write-Host 'LDPlayer 0 identifiers and SD card cached for this run.'
    }finally{if($disk){$disk.Dispose()};foreach($lock in $locks){$lock.Dispose()}}
}
function Assert-LauncherBackupInstanceClosed {
    param($Settings,[int]$Id)
    if($Id -le 0){throw 'LDPlayer 0 is not an account backup target.'}
    $inventory=Get-BootInventory $Settings
    if(-not $inventory -or -not $inventory.ContainsKey($Id)){throw "LDPlayer $Id is missing from the inventory. Its backup was not changed."}
    $row=$inventory[$Id]
    if($row.ProcessId -gt 0 -or $row.AndroidStarted -or $row.UiProcessId -gt 0 -or $row.VmProcessId -gt 0){throw "Close LDPlayer $Id before backing it up. Other instances can stay running."}
    if(@(Get-InstanceRestorationHostProcesses -Settings $Settings -OldId $Id -Inventory $inventory).Count){throw "LDPlayer $Id still has a background process. Its backup cannot start yet."}
}
function Lock-LauncherBackupSource {
    param([string]$Path)
    return [IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
}
function Get-LauncherSessionAssetPattern {
    return '^(?:cache/rbx-storage(?:/|$)|files/(?:ota_rbxm_decompressed_cache(?:/|$)|UniversalApp_cache(?:_checksum)?$)|files/appData/(?:OTAPatchBackups(?:/|$)|rbx-storage\.(?:db(?:-(?:wal|shm|journal))?|id)$))'
}
function Test-LauncherCurrentSessionBackup {
    param($Backup)
    return ((Test-LauncherExpandedSessionBackup $Backup) -and $Backup.Manifest.Profile -ceq 'StrictAssetAppDataV2')
}
function New-LauncherStrictAssetPolicy {
    param($Settings,[string]$Session)
    Initialize-OfflineDiskNative
    $tools=Initialize-LauncherOfflineImportTools $Settings ([string]$Settings.StopFilePath)
    $policy=[LauncherStrictAssetPolicy]::new();$policy.Configure($Session,'',(Join-Path $tools 'zstd.exe'));return $policy
}
function Test-LauncherRestoredSessionFiles {
    param($Settings,[string]$DiskPath,$Backup,$Records,$Removed=@(),$IdentityFiles=@())
    $disk=[LauncherOfflineDisk]::new($DiskPath)
    try{
        foreach($package in $Settings.GamePackages){
            $entries=[Collections.Generic.List[LauncherImportEntry]]::new()
            foreach($record in @($Records|Where-Object{$_.Path.StartsWith('data/'+$package+'/',[StringComparison]::Ordinal)})){
                $e=[LauncherImportEntry]::new();$e.Path=$record.Path;$e.Type=if($record.Kind -eq 'Directory'){'5'}elseif($record.Kind -eq 'Link'){'2'}else{'0'};$e.Mode=$record.Mode;$e.Uid=$record.Uid;$e.Gid=$record.Gid;$e.Size=$record.Length;$e.Hash=$record.Hash;$e.Link=$record.Link;$entries.Add($e)
            }
            $owner=$disk.ImportOwners($package);$disk.VerifyImported($entries.ToArray(),$package,$owner[0],$owner[1],[string]$Settings.StopFilePath)
        }
        foreach($path in $Removed){if($disk.ImportPathExists($path)){throw 'An old template app-data file was not removed.'}}
    }finally{$disk.Dispose()}
    $accounts=Read-OfflineBackupAccounts $DiskPath $Settings.GamePackages ([IO.Path]::GetDirectoryName($DiskPath))
    $identityDisk=[LauncherOfflineDisk]::new($DiskPath);try{Test-LauncherCopiedAndroidIdentityFiles $identityDisk $IdentityFiles}finally{$identityDisk.Dispose()}
    try{foreach($package in $Settings.GamePackages){$saved=[LauncherOfflineSession]::Read((Get-LauncherSessionCoreBackupPath $Backup $package 'Cookies'));if(-not $saved -or $accounts[$package].Session -cne $saved){throw "Restored login session differs from its backup for $package."};foreach($field in @('userId','username','displayName')){if([string]$accounts[$package].Profile[$field] -cne [string]$Backup.Manifest.Apps.$package.Profile.$field){throw 'Restored account identity differs from its backup.'}}}}finally{foreach($package in $Settings.GamePackages){$accounts[$package].Session=$null}}
}

function Test-LauncherRecoveryIdentity {
    param($Settings,[int]$Id,$Plan,[string]$Directory,[string]$ConfigPath)
    $unique=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach($value in @($Plan.VmUuid,$Plan.DataUuid,$Plan.SdUuid)){$parsed=[guid]::Empty;if(-not [guid]::TryParse([string]$value,[ref]$parsed) -or $parsed -eq [guid]::Empty -or -not $unique.Add($parsed.ToString())){throw 'Restored VM and disk UUIDs must be valid and distinct.'}}
    foreach($name in @('data.vmdk','sdcard.vmdk')){$expected=if($name -ceq 'data.vmdk'){$Plan.DataUuid}else{$Plan.SdUuid};if((Get-TemplateDiskDescriptor (Join-Path $Directory $name)).Uuid -ine $expected){throw 'Restored disk UUID did not verify.'}}
    $xml=[xml]::new();$xml.XmlResolver=$null;$xml.Load((Join-Path $Directory 'leidian.vbox'));$machine=$xml.SelectSingleNode('//*[local-name()="Machine"]')
    if(-not $machine -or $machine.name -cne "leidian$Id" -or $machine.uuid.Trim('{}') -ine $Plan.VmUuid){throw 'Restored VM identity did not verify.'}
    $registered=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach($disk in $machine.SelectNodes('.//*[local-name()="HardDisk"]')){if(-not $registered.Add(([string]$disk.uuid).Trim('{}'))){throw 'A disk UUID is registered twice.'}}
    foreach($name in @('data.vmdk','sdcard.vmdk')){
        $expected=if($name -ceq 'data.vmdk'){$Plan.DataUuid}else{$Plan.SdUuid};$disks=@($machine.SelectNodes('.//*[local-name()="HardDisk"]')|Where-Object{[string]$_.location -ceq $name});$images=@($machine.SelectNodes('.//*[local-name()="Image"]')|Where-Object{([string]$_.uuid).Trim('{}') -ieq $expected})
        if($name -ceq 'sdcard.vmdk' -and $disks.Count -eq 0 -and $images.Count -eq 0){continue}
        if($disks.Count -ne 1 -or ([string]$disks[0].uuid).Trim('{}') -ine $expected -or $images.Count -ne 1){throw ('Restored disk registration references did not verify for '+$name+'.')}
    }
    foreach($image in $machine.SelectNodes('.//*[local-name()="Image"]')){if(-not $registered.Contains(([string]$image.uuid).Trim('{}'))){throw 'A restored disk attachment refers to an unregistered UUID.'}}
    $configuration=ConvertFrom-Json ([IO.File]::ReadAllText($ConfigPath))
    if($configuration.'basicSettings.rootMode' -or $configuration.'basicSettings.autoRun'){throw 'Root and automatic launch must remain disabled during restoration.'}
    foreach($name in $Plan.Identity.ConfigValues.Keys){if((ConvertTo-Json -InputObject $configuration.$name -Depth 40 -Compress) -cne (ConvertTo-Json -InputObject $Plan.Identity.ConfigValues[$name] -Depth 40 -Compress)){throw 'Restored Android device settings differ from the cached template.'}}
    foreach($adapter in $machine.SelectNodes('.//*[local-name()="Adapter"]')){if([string]$adapter.MACAddress -ine [string]$Plan.AdapterMacs[[string]$adapter.slot]){throw 'Restored network adapter MAC did not verify.'}}
}
function Test-LauncherSessionAssetPath {
    param([string]$Path)
    return $Path -cmatch (Get-LauncherSessionAssetPattern)
}
function Test-LauncherCopiedAndroidIdentityFiles {
    param($Disk,$IdentityFiles)
    foreach($file in @($IdentityFiles)){
        if(-not $file){continue};$bytes=$Disk.TryRead($file.Path)
        if($null -eq $bytes -or $bytes.LongLength -ne $file.Length -or [LauncherSessionFiles]::Hash($bytes) -ine $file.Hash){throw 'Copied Android identity settings differ from LDPlayer 0.'}
    }
}
function Get-LauncherRecoveryIdentity {
    param($Settings,[int]$Id,$TemplateConfiguration,[switch]$KeepTemplateMac)
    if($Id -le 0){throw 'Instance restoration requires a non-template ID.'}
    if(-not $TemplateConfiguration){$template=Get-LauncherTemplateFiles $Settings;$TemplateConfiguration=ConvertFrom-Json ([IO.File]::ReadAllText($template.ConfigFile))}
    foreach($name in @('phoneAndroidId','phoneIMEI','phoneIMSI','phoneSimSerial')){
        $value=[string]$TemplateConfiguration.('propertySettings.'+$name)
        if([string]::IsNullOrWhiteSpace($value) -or $value -ieq 'auto'){throw "LDPlayer 0 has no fixed $name value to copy."}
    }
    $mac=[string]$TemplateConfiguration.'propertySettings.macAddress'
    if($KeepTemplateMac){if($mac -notmatch '^[a-fA-F0-9]{12}$'){throw 'LDPlayer 0 has no fixed MAC address to copy.'}}
    else{$mac=Get-LauncherRecoveryMac $Settings $Id -AdditionalForbidden @($mac)}
    $values=@{};foreach($property in $TemplateConfiguration.PSObject.Properties){if($property.Name -like 'propertySettings.*' -and ($KeepTemplateMac -or $property.Name -cne 'propertySettings.macAddress')){$values[$property.Name]=$property.Value}}
    return @{AndroidId=[string]$TemplateConfiguration.'propertySettings.phoneAndroidId';Imei=[string]$TemplateConfiguration.'propertySettings.phoneIMEI';Imsi=[string]$TemplateConfiguration.'propertySettings.phoneIMSI';Sim=[string]$TemplateConfiguration.'propertySettings.phoneSimSerial';Phone=[string]$TemplateConfiguration.'propertySettings.phoneNumber';Mac=$mac;ConfigValues=$values}
}

function Assert-LauncherSessionRelativePath {
    param([string]$Path)
    if(-not $Path -or $Path.Length -gt 900 -or $Path -match '[\\\x00-\x1f]' -or $Path.StartsWith('/') -or @($Path.Split('/')|Where-Object{$_ -in @('','.','..')}).Count){throw 'Unsafe app-data relative path.'}
}
function Write-LauncherInstanceRestorationRequest {
    param($Settings,[int]$Id,[string]$Reason)
    if($Id -le 0 -or $Settings.ExcludedLdPlayerIds -contains $Id){return}
    if(Read-PendingInstanceRestoration $Settings $Id){return}
    $path=Get-InstanceRestorationPath $Settings $Id;[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))|Out-Null
    Write-TemplateStageManifest $path @{Version=2;Kind='InstanceRestoration';Id=$Id;Token=[guid]::NewGuid().ToString('N');Phase='Queued';Reason=$Reason;SourceHostProcesses=@();CreatedUtc=[datetime]::UtcNow.ToString('o')}
}
function Initialize-LauncherTargetedEditor {
    param($Settings,[string]$StopPath)
    $tools=Initialize-LauncherOfflineImportTools $Settings $StopPath
    $path=Join-Path $tools 'session-editor.exe';$hash='6DC167ACD7F79C03FBA6C783D2E99C2348BBE9F84AC9BCA2EB955B683B4A09AE'
    if(-not [IO.File]::Exists($path) -or (Get-FileHash -LiteralPath $path).Hash -cne $hash){
        $bytes=[Convert]::FromBase64String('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SI2FFP7//0mJwkyJ0egd7f//SMHgCUiJBctTAABIjYUs/v//SYnCTInR6OHs//+JBftTAABIjYUw/v//SYnCTInR6Ojs//9IweAJSIkFplMAAEiNhTj+//9JicJMidHoy+z//0jB4AlIiQWBUwAASIsFclMAAEiB+AACAAAPgigAAABIiwVeUwAASIH4AAAAAQ+HFAAAAIsFk1MAAIP4AA+EBQAAAOkSAAAASI0FzD0AAEmJwkyJ0eiS7P//SIsFHFMAAEiLDR1TAABIMdJI9/GLDVlTAABIAchIg+gBiw1MUwAASDHSSPfxiQVEUwAAiwU+UwAASLkIAAAAAAAAAEmJy0mJwkyJ0UyJ2ujvMAAASIkFIFMAALgAAgAASYnASI2FAPz//0mJw0i4AAAAAAAAAABJicJMidFMidrow+///0iNhdb9//9JicJMidHovOv//0jB4AlIiQWhUgAASIsFmlIAAEiBwAAEAAC5AAQAAEmJyEiNjQD4//9JictJicJMidFMidroeO///0iNhTj4//9JicJMidHoSev//w+3wIH4U+8AAA+EEgAAAEiNBdc8AABJicJMidHoj+v//0iNhQT4//9JicJMidHoPuv//0iNjWD4//9JicpIiYXo9///TInR6CXr//+B4IAAAACD+AAPhBsAAABIjYVQ+f//SYnCTInR6ATr//9IweAg6Q8AAABIuAAAAAAAAAAA6QAAAACLjej3//9IAcFIjYUY+P//SYnCSImN4Pf//0yJ0ejK6v//SLkABAAAAAAAAEiJjdj3//9IicFIi4XY9///SNPgSIuN4Pf//0gPr8hIiQ2SUQAASI2FYPj//0mJwkyJ0eiI6v//g+AEg/gAD4UmAAAASI2FOvj//0mJwkyJ0ehC6v//D7fAg+ABg/gAD4QFAAAA6RIAAABIjQXWOwAASYnCTInR6IPq//9IiwU1UQAASIHA//8AAEjB6BBIiQVjUQAASLgIAAAAAAAAAEmJw0iLBU9RAABJicJMidFMidro+S4AAEiJBTJRAABIuPAAAAAAAAAASYnAuAAAAABJicNIjQWOUQAASYnCTInRTIna6NAuAABIuAe3K38AAAAASIkFb1EAAEiNBYQ7AABIiQVpUQAASI0Fgfj//0iJBWNRAABIjQUR+f//SIkFXVEAAEiNBR75//9IiQVXUQAASI0FPPn//0iJBYFRAABIiQVKUQAASI0Fxvn//0iJBXRRAABIiQU9UQAASI0FUPr//0iJBTdRAABIjQVd+v//SIkFMVEAAEiLBZpQAABIg/gAD4Q7AAAASI0FETsAAEmJwEiNBQM7AABJicNIiwV1UAAASYnCTInRTIna6M8tAABIiwVgUAAASYnCTInR6DUuAABIjQW2TwAASIlEJChIjQWSUAAASIlEJCC4AAAAAEmJwbgAAAAASYnAuAEAEgBJicNIjQWzOgAASYnCTInRTInaTIsdnk4AAEH/00iNDao6AABJictJicJMidFMidroM+n//0iLBexPAABIg/gAD4Q7AAAASI0FpDoAAEmJwEiNBZY6AABJicNIiwXHTwAASYnCTInRTIna6CEtAABIiwWyTwAASYnCTInR6IctAABIiwUITwAASYnCTInRTIsdM04AAEH/00iNDWo6AABJictJicJMidFMidrouOj//0iLBXFPAABIg/gAD4Q7AAAASI0FWjoAAEmJwEiNBUw6AABJicNIiwVMTwAASYnCTInRTIna6KYsAABIiwU3TwAASYnCTInR6AwtAADJw1VIieVIgexAAAAASIlNEEiNRfxIiUQkIEiLRRBJicG4AgAAAEmJwLgCAAAASYnDSIsFXE4AAEmJwkyJ0UyJ2kyLHYxNAABB/9NIi00QSYnLSYnCTInRTIna6Azo//+LRfzJw1VIieVIgexAAAAASIlNEEiJVRhIi0UQSYnCTInR6I0sAABIiUX4uC8AAABJicNIi0X4SYnCTInRTIna6HcsAABIiUXwSItF8EiD+AAPhAUAAADpEgAAAEiNBW05AABJicJMidHoRef//0iLRfBIg8ABSYnDSItFGEmJwkyJ0UyJ2ug5LAAASItF8LkAAAAAiAhIi0X4D74Ig/kAD4QFAAAA6QwAAABIjQUyOQAA6QQAAABIi0X4SYnCTInR6Nz+//+JRexIi0X4SYnCTInR6JwrAACLRezJw1VIieVIgewgAAAASIlNEEiJVRi4AAEAAEmJwUiLRRhJicCLRRBJicNIiwUoTQAASYnCTInRTInaTIsdYEwAAEH/00iNDcA4AABJictJicJMidFMidro1eb//8nDVUiJ5UiB7CAAAABIiU0QSIlVGLgAAQAASYnBSItFGEmJwItFEEmJw0iLBcxMAABJicJMidFMidpMix0MTAAAQf/TSI0NbzgAAEmJy0mJwkyJ0UyJ2uh55v//ycNVSInlSIHsYAQAAEiJTRBIi0UQSYnDSI2FAPz//0mJwkyJ0UyJ2ugEKwAASI2F/Pv//0iJRCQgSI2FAPz//0mJwbgCAAAASYnAuAIAAABJicNIiwVHTAAASYnCTInRTInaTIsdd0sAAEH/00iD+AAPhKUAAAC4LwAAAEmJw0iNhQD8//9JicJMidFMidrolSoAAEiJhej7//9Ii4Xo+///SIP4AA+EBQAAAOkSAAAASI0FsjcAAEmJwkyJ0ehd5f//SIuF6Pv//0iNjQD8//9IOcgPhS8AAABIjQWgNwAASYnDSI2FAPz//0mJwkyJ0UyJ2ug4KgAAuAIAAACJhfz7///pEwAAAEiLhej7//+5AAAAAIgI6RH///9Ii0UQSYnCTInR6A4qAABIgfgABAAAD4MXAAAAiwUDTgAAgfggTgAAD40FAAAA6RIAAABIjQUtNwAASYnCTInR6L/k//+LBdpNAACLDdhNAAA5yA+FmQAAAIsFyk0AAIP4AA+EDgAAAIsFu00AAMHgAekKAAAAuCAAAADpAAAAAIkFo00AAIsFnU0AAEhjwEi5EAQAAAAAAABID6/BSYnDSIsFdk0AAEmJwkyJ0UyJ2uhwKQAASImF4Pv//0iLheD7//9Ig/gAD4QFAAAA6RIAAABIjQWsNgAASYnCTInR6CDk//9Ii4Xg+///SIkFK00AAIsFLU0AAEiJwYPAAYkFIU0AAEhjyUi4EAQAAAAAAABID6/ISIsFAU0AAEgByEiJhdj7//9Ii4XY+///SItNEEmJy0mJwkyJ0UyJ2ujTKAAASI2F8Pv//0mJwIuF/Pv//0mJw0iLBSlKAABJicJMidFMidpMix3hSQAAQf/TSI0NKDYAAEmJy0mJwkyJ0UyJ2ujW4///SIuF8Pv//0mJwkyJ0UyLHbpJAABB/9NIjQ0NNgAASYnLSYnCTInRTIna6Kfj//9Ii4XY+///SIHAAAQAAEiLjdj7//9IgcEIBAAASYnJSYnASI0F5zUAAEmJw0iLhfD7//9JicJMidFMidpMix10SQAAQf/TSI0N1DUAAEmJy0mJwkyJ0UyJ2uhJ4///SI2F8Pv//0mJwkyJ0UyLHT1JAABB/9NIjQ24NQAASYnLSYnCTInRTIna6Brj///Jw1VIieVIgexAAAAASIlNEEiJVRiLBcdLAACD6AGJRfyLRfyD+AAPjNYBAADpDgAAAItF/EiJwYPA/4lF/Ovhi0X8SGPASLkQBAAAAAAAAEgPr8FIiw1/SwAASAHBSIlN8EiLRfBJicJMidHoaScAAIlF7EiLRfCLTexIY8lJichJicNIi0UYSYnCTInRTIna6FQnAACD+AAPhAUAAADpWgEAAItF7EhjwEiLTRhIAcEPvgGD+AAPhB4AAACLRexIY8BIi00YSAHBD74Bg/gvD4QFAAAA6SMBAABIjUXgSYnAi0UQSYnDSIsFU0gAAEmJwkyJ0UyJ2kyLHQtIAABB/9NIjQ2zNAAASYnLSYnCTInRTIna6ADi//9Ii0XgSYnCTInRTIsd50cAAEH/00iNDZo0AABJictJicJMidFMidro1OH//0iLRfBIgcAABAAASItN8EiBwQgEAABIixFJidFIiwhJichIjQVzNAAASYnDSItF4EmJwkyJ0UyJ2kyLHaxHAABB/9NIjQ1jNAAASYnLSYnCTInRTIna6Hnh//9Ii0XgSYnCTInRTIsdaEcAAEH/00iNDUg0AABJictJicJMidFMidroTeH//0iNReBJicJMidFMix1ERwAAQf/TSI0NLzQAAEmJy0mJwkyJ0UyJ2ugh4f//6QUAAADpL/7//8nDuECCAADo4yQAAJBIiU0QSItFEEmJwkyJ0eiN+P//iYX8ff//SI2FAID//0mJw0iLRRBJicJMidFMidrozvj//4mF+H3//0iNhQB///9JicOLhfx9//9JicJMidFMidrogvn//0iNhQB///9JicJMidHo39///w+3wIHgAPAAAIH4AEAAALgAAAAAD5TAiYX0ff//i4X0ff//g/gAD4QFAAAA6R0AAABIjYUaf///SYnCTInR6Jzf//8Pt8CD6AHpBQAAALgAAAAAZomF8n3//w+3hfJ9//9miYUaf///uAAAAABIiUQkIIuF/H3//0mJwUiNhQCA//9JicCLhfh9//9JicNIiwUyRgAASYnCTInRTInaTIsdokUAAEH/00iNDQAzAABJictJicJMidFMidro39///w+3hfJ9//+D+AAPhAUAAADpVAEAAEiNhQB///9JicCLhfx9//9JicNIiwXYRQAASYnCTInRTInaTIsdaEUAAEH/00iNDcAyAABJictJicJMidFMidrohd///0iNhQB///9JicNIiwWcRQAASYnCTInRTInaTIsdHEUAAEH/04P4AA+EcAAAAEi4//////////9IiUQkKEi4AAAAAAAAAABIiUQkIEi4AAAAAAAAAABJicFIjYUAf///SYnAi4X8ff//SYnDSIsFO0UAAEmJwkyJ0UyJ2kyLHcNEAABB/9NIjQ1AMgAASYnLSYnCTInRTIna6Oje//9IuAAAAAAAAAAASYnCTInR6DIhAACJhRR///9IjYUAf///SYnDi4X8ff//SYnCTInRTIna6Nz3//+LhfR9//9JicG4/////0mJwIuF/H3//0mJw0iLBbZEAABJicJMidFMidpMix0uRAAAQf/T6R4AAABIjYUAf///SYnDi4X8ff//SYnCTInRTIna6IX3//+LhfR9//+D+AAPhG4AAABIjYUAfv//SYnDi4X4ff//SYnCTInRTIna6Pz2//9IjYUafv//SYnCTInR6Fnd//8Pt8CD+AEPjhQAAAAPt4Uafv//SInBg8D/ZomFGn7//0iNhQB+//9JicOLhfh9//9JicJMidFMidroCPf//8nDuDCCAADopyEAAJBIiU0QSIlVGEiLRRBIg8AISIsISIlN+EiNhfh///9JicNIi0X4SYnCTInRTIna6JT1//+JhfR+//9Ii0UQSIsID74BiYXkfv//SItFEEiDwBC5CgAAAEmJyEi5AAAAAAAAAABJictIiwhJicpMidFMidroLyIAAImF4H7//0iLRRBIg8AYuQoAAABJichIuQAAAAAAAAAASYnLSIsISYnKTInRTIna6PshAACJhdx+//9Ii0UQSIPAILkKAAAASYnISLkAAAAAAAAAAEmJy0iLCEmJykyJ0UyJ2ujHIQAAiYXYfv//SItFEEiDwCi5CgAAAEmJyEi5AAAAAAAAAABJictIiwhJicpMidFMidrokyEAAImF1H7//4uF5H7//4P4RA+FRAEAAEiNhfB+//9IiUQkIEiLRfhJicG4AgAAAEmJwLgCAAAASYnDSIsFpEIAAEmJwkyJ0UyJ2kyLHdRBAABB/9NIg/gAD4T4AAAASI2F+H///0mJwbgAAAAASYnAi4X0fv//SYnDSIsFZUIAAEmJwkyJ0UyJ2kyLHbVBAABB/9NIiYXofv//SIuF6H7//0iD+AAPhHcAAACLhfR+//9JicNIiwUqQgAASYnCTInRTInaTIsdgkEAAEH/00iNDUIvAABJictJicJMidFMidro19v//0iNhfh///9JicG4AAAAAEmJwIuF9H7//0mJw0iLBd1BAABJicJMidFMidpMix0tQQAAQf/TSImF6H7//0iNBQYvAABJicNIi4Xofv//SYnCTInRTIna6Hzb//9Ii0X4SYnCTInR6APz//+JhfB+///pFAkAAIuF5H7//4P4TA+FdwAAAEiLRRBIg8AwSIsISIlMJCBIjYX4f///SYnBuAAAAABJicCLhfR+//9JicNIiwVJQQAASYnCTInRTInaTIsd4UAAAEH/00iNDY4uAABJictJicJMidFMidro9tr//0iLRfhJicJMidHoffL//4mF8H7//+mOCAAASI2F8H7//0iJRCQgSLgAAAAAAAAAAEmJwbiAgQAASYnAi4X0fv//SYnDSIsF00AAAEmJwkyJ0UyJ2kyLHTNAAABB/9NIjQ0nLgAASYnLSYnCTInRTIna6IDa//+4AQAAAEiJRCQgi4Xwfv//SYnBSI2F+H///0mJwIuF9H7//0mJw0iLBXtAAABJicJMidFMidpMix3jPwAAQf/TSImF6H7//0iLheh+//9Ig/gAD4SCAAAAi4X0fv//SYnDSIsFQEAAAEmJwkyJ0UyJ2kyLHZg/AABB/9NIjQ2mLQAASYnLSYnCTInRTIna6O3Z//+4AQAAAEiJRCQgi4Xwfv//SYnBSI2F+H///0mJwIuF9H7//0mJw0iLBeg/AABJicJMidFMidpMix1QPwAAQf/TSImF6H7//0iNBVotAABJicNIi4Xofv//SYnCTInRTIna6IfZ//+4AAAAAEmJwbgBAAAASYnAi4Xwfv//SYnDSIsFjz8AAEmJwkyJ0UyJ2kyLHQc/AABB/9NIuAABAAAAAAAASYnAuAAAAABJicNIjYX4fv//SYnCTInRTIna6IodAAC4gIEAAGaJhfh+//+4AQAAAGaJhRJ///+4AAAIAImFGH///7gK8wAAZomFIH///7gEAAAAZomFJH///0iNhfh+//9JicCLhfB+//9JicNIiwX9PgAASYnCTInRTInaTIsdRT4AAEH/00iNDYgsAABJictJicJMidFMidroqtj//0i4AAAAAAAAAABIiYWofv//uCAAAACJhTB+//+LRRiD+AkPhbkAAABIi0UQSIPAOEiLCEmJykyJ0egsHQAASIP4QA+FmQAAAEiLRRBIg8A4SI0NOiwAAEmJy0iLCEmJykyJ0UyJ2ugfHQAASIP4QA+FbAAAAEiLRRBIg8BASIsID74Bg/gAD4RVAAAASItFEEiDwEBIjQ0NLAAASYnLSIsISYnKTInRTIna6NscAABIi00QSIPBQEiLEUmJ0kiJhSB+//9MidHonhwAAEiLjSB+//9IOcEPhQUAAADpEgAAAEiNBcsrAABJicJMidHoXtf//0iLRRBIg8BAuQoAAABJichIuQAAAAAAAAAASYnLSIsISYnKTInRTIna6HEcAABIiYWgfv//SItFEEiDwDBIuQAAAAAAAAAASIlMJDC5AAAACEiJTCQouQMAAABIiUwkIEi5AAAAAAAAAABJicm5AQAAAEmJyLkAAACASYnLSIsISYnKTInRTIna6LEbAABIiYXAfv//SIuFwH7//0iD+P8PhRIAAABIjQU6KwAASYnCTInR6KbW//+4AAAAAEmJwkyJ0ejfGwAASI2FHH7//0mJw0iLhcB+//9JicJMidFMidroYBsAAImFGH7//4uFGH7//4P4/w+FIAAAAOjWGgAAg/gAD4QSAAAASI0F9yoAAEmJwkyJ0ehC1v//i4Ucfv//SMHgIIuNGH7//0gJyEiJhbB+//9Ii4Wwfv//SIuNoH7//0g5yA+EEgAAAEiNBcoqAABJicJMidHo/9X//0iNhbh+//9IiUQkILgAAAAASYnBSLgAAAAAAAAAAEmJwLgMgAAASYnDSIsF8DwAAEmJwkyJ0UyJ2kyLHfA8AABB/9OD+AAPhAUAAADpEgAAAEiNBZAqAABJicJMidHonNX//0iNhch+//9JicG4AQAAAEmJwIuF8H7//0mJw0iLBfs7AABJicJMidFMidpMix2bOwAAQf/TSI0NXioAAEmJy0mJwkyJ0UyJ2uio1f//6AXW//9IuAAAAAAAAAAASIlEJCBIjYWcfv//SYnBuAAAEABJicBIiwVzPAAASYnDSIuFwH7//0mJwkyJ0UyJ2uizGQAAg/gAD4QFAAAA6RIAAABIjQUNKgAASYnCTInR6OrU//+LhZx+//+D+AAPhAUAAADpBQAAAOkPAQAAuAAAAABJicGLhZx+//9JicBIiwUKPAAASYnDSIuFuH7//0mJwkyJ0UyJ2kyLHdg7AABB/9OD+AAPhAUAAADpEgAAAEiNBbYpAABJicJMidHofNT//4uFnH7//0iLjah+//9IAcFIiY2ofv//SIuFqH7//0iLjaB+//9IOcgPhhIAAABIjQWKKQAASYnCTInR6DzU//9IjYWYfv//SYnBi4Wcfv//SYnASIsFczsAAEmJw0iLhch+//9JicJMidFMidpMix1BOgAAQf/TSI0NYSkAAEmJy0mJwkyJ0UyJ2uhG1P//i4WYfv//i42cfv//OcgPhBIAAABIjQVMKQAASYnCTInR6MfT///pc/7//0iLhah+//9Ii42gfv//SDnID4VdAAAAuAAAAABIiUQkIEiNhTB+//9JicFIjYV4fv//SYnAuAIAAABJicNIi4W4fv//SYnCTInRTInaTIsdrzoAAEH/04P4AA+EFAAAAIuFMH7//4P4IA+FBQAAAOkSAAAASI0F1igAAEmJwkyJ0eg80///uAAAAACJhSx+//+LhSx+//+D+CAPjWIAAADpFAAAAIuFLH7//0iJwYPAAYmFLH7//+vYi4Usfv//weABSGPASI2NN37//0gBwYuFLH7//0hjwEiNlXh+//9IAcIPtgJJicBIjQV9KAAASYnDSYnKTInRTIna6BMYAADro7gAAAAAiIV3fv//SItFEEiDwDhIiwhJictIjYU3fv//SYnCTInRTIna6OsXAACD+AAPhBIAAABIjQUxKAAASYnCTInR6HfS//9Ii4W4fv//SYnCTInRTIsdrDkAAEH/00iLhcB+//9JicJMidHorxcAAEiLhch+//9JicJMidFMix17OAAAQf/TSI0NCSgAAEmJy0mJwkyJ0UyJ2uh40v//iwV6OQAASInBg8ABiQVuOQAASIsFXzkAAEiLjah+//9IAchIiQVOOQAASI2F+H7//0mJw4uF8H7//0mJwkyJ0UyJ2ugB6///i4Xkfv//g/hEuAAAAAAPlMCD+AAPhAUAAADpMwAAAIuF5H7//4P4TLgAAAAAD5TAg/gAD4QFAAAA6QoAAAC4AIAAAOkFAAAAuACgAADpBQAAALgAQAAAi43gfv//CcGB4f//AABmiY34fv//i4Xcfv//geD//wAAZomF+n7//4uF3H7//8HoEIHg//8AAGaJhXB///+Lhdh+//+B4P//AABmiYUQf///i4XYfv//wegQgeD//wAAZomFcn///4uF1H7//4mFCH///0iNhfh+//9JicOLhfB+//9JicJMidFMidroder//0iLRfhJicOLhfB+//9JicJMidFMidroFe7//8nDuICBAADo+RQAAJBIiU0QSIlVGItFEIP4BQ+EKwAAAOgfFQAASIPAYEiNDZcmAABJictJicJMidFMidroExUAALgCAAAA6T4TAABIi0UYSIPAGEiLCEmJyEiNBagmAABJicNIjYUAgP//SYnCTInRTIna6KwVAABIjQWSJgAASYnDSI2FAID//0mJwkyJ0UyJ2uilFQAASIkFTjcAAEiLBUc3AABIg/gAD4Q7AAAASI0FYiYAAEmJwEiNBVQmAABJicNIiwUiNwAASYnCTInRTIna6HwUAABIiwUNNwAASYnCTInR6OIUAABIjQU8JgAASYnCTInR6EgVAABIiYX4f///SIuF+H///0iD+AAPhAUAAADpEgAAAEiNBRomAABJicJMidHoqM///0iNBSkmAABJicNIi4X4f///SYnCTInRTIna6AIVAABIiQWrNgAASI0FGCYAAEmJw0iLhfh///9JicJMidFMidro3BQAAEiJBY02AABIjQUCJgAASYnDSIuF+H///0mJwkyJ0UyJ2ui2FAAASIkFbzYAAEiNBeolAABJicNIi4X4f///SYnCTInRTIna6JAUAABIiQVRNgAASI0F1iUAAEmJw0iLhfh///9JicJMidFMidroahQAAEiJBTM2AABIiwUMNgAASIP4AA+EmAAAAEiLBQM2AABIg/gAD4SHAAAASIsF+jUAAEiD+AAPhHYAAABIiwXxNQAASIP4AA+EZQAAAEiLBeg1AABIg/gAD4RUAAAAuAAAAPBIiUQkILgYAAAASYnBSLgAAAAAAAAAAEmJwEi4AAAAAAAAAABJicNIjQWDNQAASYnCTInRTInaTIsdezUAAEH/04P4AA+EBQAAAOkSAAAASI0FGCUAAEmJwkyJ0egvzv//SLgAABAAAAAAAEmJwkyJ0ejjEgAASIkFZDUAAEiLBV01AABIg/gAD4QFAAAA6RIAAABIjQXyJAAASYnCTInR6OvN//9IjQX2JAAASYnCTInR6FoTAABIjQ3xJAAASYnLSYnCTInRTIna6DoTAABIi00YSIPBCEiLEUmJ0kiJhfB///9MidFMi53wf///Qf/TSI0FyCQAAEmJwkyJ0ej+EgAASImF6H///0iLheh///9Ig/gAD4QFAAAA6RIAAABIjQWlJAAASYnCTInR6F7N//9IjQWfJAAASYnDSIuF6H///0mJwkyJ0UyJ2ui4EgAASImF4H///0yLneB///9B/9NIjQV/JAAASYnCTInR6I0SAABIiYXYf///SIuF2H///0iD+AAPhAUAAADpEgAAAEiNBWAkAABJicJMidHo7cz//0iNBVokAABJicNIi4XYf///SYnCTInRTIna6EcSAABIiQVwMgAASIsFaTIAAEiD+AAPhAUAAADpEgAAAEiNBSokAABJicJMidHon8z//0iNBTwkAABJicNIi4XYf///SYnCTInRTIna6PkRAABIiQUqMgAASIsFIzIAAEiD+AAPhAUAAADpEgAAAEiNBQ0kAABJicJMidHoUcz//0iNBSAkAABJicNIi4XYf///SYnCTInRTIna6KsRAABIiQXkMQAASIsF3TEAAEiD+AAPhAUAAADpEgAAAEiNBfgjAABJicJMidHoA8z//0iNBRIkAABJicNIi4XYf///SYnCTInRTIna6F0RAABIiQWeMQAASIsFlzEAAEiD+AAPhAUAAADpEgAAAEiNBeMjAABJicJMidHotcv//0iNBfYjAABJicNIi4XYf///SYnCTInRTIna6A8RAABIiQVYMQAASIsFUTEAAEiD+AAPhAUAAADpEgAAAEiNBdEjAABJicJMidHoZ8v//0iNBe4jAABJicNIi4XYf///SYnCTInRTIna6MEQAABIiQUSMQAASIsFCzEAAEiD+AAPhAUAAADpEgAAAEiNBcojAABJicJMidHoGcv//0iNBegjAABJicNIi4XYf///SYnCTInRTIna6HMQAABIiQXMMAAASIsFxTAAAEiD+AAPhAUAAADpEgAAAEiNBcMjAABJicJMidHoy8r//0iNBeAjAABJicNIi4XYf///SYnCTInRTIna6CUQAABIiQWGMAAASIsFfzAAAEiD+AAPhAUAAADpEgAAAEiNBbEjAABJicJMidHofcr//0iNBcQjAABJicNIi4XYf///SYnCTInRTIna6NcPAABIiQVAMAAASIsFOTAAAEiD+AAPhAUAAADpEgAAAEiNBZojAABJicJMidHoL8r//0iNBbIjAABJicNIi4XYf///SYnCTInRTIna6IkPAABIiQX6LwAASIsF8y8AAEiD+AAPhAUAAADpEgAAAEiNBYcjAABJicJMidHo4cn//0iNBZ4jAABJicNIi4XYf///SYnCTInRTIna6DsPAABIiQW0LwAASIsFrS8AAEiD+AAPhAUAAADpEgAAAEiNBW4jAABJicJMidHok8n//0iNBYAjAABJicNIi4XYf///SYnCTInRTIna6O0OAABIiQVuLwAASIsFZy8AAEiD+AAPhAUAAADpEgAAAEiNBVIjAABJicJMidHoRcn//0iNBWYjAABJicNIi4XYf///SYnCTInRTIna6J8OAABIiQUoLwAASIsFIS8AAEiD+AAPhAUAAADpEgAAAEiNBUQjAABJicJMidHo98j//0iNBWQjAABJicNIi4XYf///SYnCTInRTIna6FEOAABIiQXiLgAASIsF2y4AAEiD+AAPhAUAAADpEgAAAEiNBUcjAABJicJMidHoqcj//0iNBWwjAABJicNIi4XYf///SYnCTInRTIna6AMOAABIiQWcLgAASIsFlS4AAEiD+AAPhAUAAADpEgAAAEiNBT0jAABJicJMidHoW8j//0iNBVAjAABJicNIi4XYf///SYnCTInRTIna6LUNAABIiQVWLgAASIsFTy4AAEiD+AAPhAUAAADpEgAAAEiNBSkjAABJicJMidHoDcj//0iNBUQjAABJicNIi4XYf///SYnCTInRTIna6GcNAABIiQUQLgAASIsFCS4AAEiD+AAPhAUAAADpEgAAAEiNBRcjAABJicJMidHov8f//0iNBSwjAABJicNIi4XYf///SYnCTInRTIna6BkNAABIiQXKLQAASIsFwy0AAEiD+AAPhAUAAADpEgAAAEiNBQEjAABJicJMidHoccf//0iNBRgjAABJicNIi4XYf///SYnCTInRTIna6MsMAABIiQWELQAASIsFfS0AAEiD+AAPhAUAAADpEgAAAEiNBe4iAABJicJMidHoI8f//0iNBQYjAABJicNIi4XYf///SYnCTInRTIna6H0MAABIiQU+LQAASIsFNy0AAEiD+AAPhAUAAADpEgAAAEiNBdwiAABJicJMidHo1cb//0iNBfQiAABJicNIi4XYf///SYnCTInRTIna6C8MAABIiQX4LAAASIsF8SwAAEiD+AAPhAUAAADpEgAAAEiNBcsiAABJicJMidHoh8b//0iNBeQiAABJicNIi4XYf///SYnCTInRTIna6OELAABIiQWyLAAASIsFqywAAEiD+AAPhAUAAADpEgAAAEiNBbsiAABJicJMidHoOcb//0iNBdQiAABJicNIi4XYf///SYnCTInRTIna6JMLAABIiQVsLAAASIsFZSwAAEiD+AAPhAUAAADpEgAAAEiNBawiAABJicJMidHo68X//0iNBcYiAABJicNIi4XYf///SYnCTInRTIna6EULAABIiQUmLAAASIsFHywAAEiD+AAPhAUAAADpEgAAAEiNBZ4iAABJicJMidHoncX//0iNBbgiAABJicNIi4XYf///SYnCTInRTIna6PcKAABIiQXgKwAASIsF2SsAAEiD+AAPhAUAAADpEgAAAEiNBY0iAABJicJMidHoT8X//0iNBaQiAABJicNIi4XYf///SYnCTInRTIna6KkKAABIiQWaKwAASIsFkysAAEiD+AAPhAUAAADpEgAAAEiNBXkiAABJicJMidHoAcX//0iNBZAiAABJicNIi4XYf///SYnCTInRTIna6FsKAABIiQVUKwAASIsFTSsAAEiD+AAPhAUAAADpEgAAAEiNBWQiAABJicJMidHos8T//0iLBcUrAABIg/gAD4Q7AAAASI0FbSIAAEmJwEiNBV8iAABJicNIiwWgKwAASYnCTInRTIna6PoIAABIiwWLKwAASYnCTInR6GAJAABIi0UYSIPAIEiLCEiJDWYrAABIi0UYSIPAEEiLCEmJykyJ0ehT1f//SItFGEiDwBhIjQ0YIgAASYnLSIsISYnKTInRTIna6IUJAABIiYXQf///SIuF0H///0iD+AAPhAUAAADpEgAAAEiNBeMhAABJicJMidHo7cP//0i4AAAEAAAAAABJicJMidHooQgAAEiJhch///+4AAAAAImFxH///0iLhdB///9JicC4AAAEAEmJw0iLhch///9JicJMidFMidroKAkAAEiD+AAPhG4CAADoS8T//7gAAAAAiYVkf///SI0FfSEAAEmJw0iLhch///9JicJMidFMidro9wgAAEiLjch///9IAcG4AAAAAIgBSI0FUCEAAEmJw0iLhch///9JicJMidFMidrozwgAAEiJhWh///9Ii4Vof///SIP4AA+EZwAAAIuFZH///4P4Cg+NWAAAAIuFZH///0iJwYPAAYmFZH///0hjyUjB4QNIjYVwf///SAHISIuNaH///0iJCEiNBd8gAABJicNIuAAAAAAAAAAASYnCTInRTIna6FkIAABIiYVof///64iLhWR///+D+AAPhAUAAADpBQAAAOnY/v//i4XEf///uWQAAACZ9/mD+gAPhXQAAACLhcR///9JicBIjQV9IAAASYnDSI2FAH///0mJwkyJ0UyJ2uiwBwAASIsFcSkAAEiD+AAPhDsAAABIjYUAf///SYnASI0FUCAAAEmJw0iLBUwpAABJicJMidFMidropgYAAEiLBTcpAABJicJMidHoDAcAAEiLhXB///8PvgiD+VMPhTgAAACLhWR///+D+AIPhBIAAABIjQUBIAAASYnCTInR6N/B//9Ii4V4f///SYnCTInR6K/b///pigAAAEiLhXB///8PvgiD+VIPhTgAAACLhWR///+D+AIPhBIAAABIjQXUHwAASYnCTInR6JTB//9Ii4V4f///SYnCTInR6Mbg///pPwAAAIuFZH///4P4Bg+NEgAAAEiNBbMfAABJicJMidHoXMH//4uFZH///0mJw0iNhXB///9JicJMidFMidrovuP//4uFxH///0iJwYPAAYmFxH///+lh/f//SIuF0H///0mJwkyJ0ei2BgAASIsFjycAAEmJwkyJ0UyLHbImAABB/9NIjQ1YHwAASYnLSYnCTInRTIna6D/B//9IuAAAAAAAAAAASIkFVicAAOhdy///SIsFUicAAEmJwkyJ0ehnBgAAg/gAD4QFAAAA6RIAAABIjQUiHwAASYnCTInR6J7A//9IjQUYJwAASIlEJChIjQX0JwAASIlEJCC4AAAAAEmJwbgAAAAASYnAuAAAEgBJicNIjQXyHgAASYnCTInRTInaTIsdACYAAEH/00iNDe4eAABJictJicJMidFMidrolcD//0i4AAAAAAAAAABIiYX4fv//iwVGKQAASGPASIuN+H7//0g5wQ+DFwIAAOkXAAAASIuF+H7//0iJwUiDwAFIiYX4fv//68tIi4X4fv//SLkQBAAAAAAAAEgPr8FIiw3zKAAASAHBSYnKTInR6LvX//+Jhdx+//9IjYXwfv//SYnAi4Xcfv//SYnDSIsFLSYAAEmJwkyJ0UyJ2kyLHeUlAABB/9NIjQ1LHgAASYnLSYnCTInRTIna6Nq///9Ii4Xwfv//SYnCTInRTIsdviUAAEH/00iNDS4eAABJictJicJMidFMidroq7///0iNheB+//9JicFIjYXofv//SYnASI0FFB4AAEmJw0iLhfB+//9JicJMidFMidpMix2GJQAAQf/TSI0NAR4AAEmJy0mJwkyJ0UyJ2uhbv///SIuF+H7//0i5EAQAAAAAAABID6/BSIsN/ycAAEgBwUiBwQgEAABIi4Xgfv//SIsRSDnQD4VZAAAASIuF+H7//0i5EAQAAAAAAABID6/BSIsNxicAAEgBwUiBwQAEAABIi4Xgfv//SYnASIsBSYnDSIuF6H7//0mJwkyJ0UyJ2uhvAwAAg/gAD4UFAAAA6RIAAABIjQVrHQAASYnCTInR6F6+//9IjYXofv//SYnCTInRTIsdwyQAAEH/00iNDWIdAABJictJicJMidFMidroiL7//0iNhfB+//9JicJMidFMix18JAAAQf/TSI0NSx0AAEmJy0mJwkyJ0UyJ2uhZvv//6e79//9IiwV1JAAASYnCTInRTIsdmCMAAEH/00iNDTAdAABJictJicJMidFMidroJb7//0iLBU4kAABJicJMidHoGwMAAEiLBQwlAABIiUQkQIsFCSUAAEiJRCQ4iwWmJAAASIlEJDCLBZckAABIiUQkKEiLBV8kAABIiUQkIEiLBUskAABJicFIiwU5JAAASYnAi4XEf///SYnDSI0FwxwAAEmJwkyJ0UyJ2ugAAwAAuAAAAADJw1VIieVIgewgAAAASIlNEEiLRRBJicJMidHo4wIAAMnDAFVIieVIgexQAAAAuAAAAACJRfy4AQAAAEmJwkyJ0ejFAgAAuAAAAwBJicO4AAABAEmJwkyJ0UyJ2uiyAgAASIsFHx4AAEiLDSAeAABIixUhHgAASIlF8EiNRfxIiUQkIIsF6iUAAEmJwUmJ0EmJy0iLRfBJicJMidFMidrodwIAAEiLBdwdAABIiw3dHQAASIsV3h0AAEiJRehIiwJJicBIiwFJicNIi0XoiwBJicJMidFMidrom+v//0mJwkyJ0ejrAAAAycMAAQQCBQQDAVBVSInlSIHsMAAAAEiJTRBIiVUYSIsFeh0AAItNEIkISIsFdh0AAEiLTRhIiQi4AAADAEmJw7gAAAEASYnCTInRTIna6NgBAABIiwVFHQAASIsNRh0AAEiLFUcdAABIiUX4SIsCSYnASIsBSYnDSItF+IsASYnCTInRTIna6ATr///JwwAAAAAASIcsJFVIjWwkCFFIielIY8BIgekAEAAASIUBSC0AEAAASD0AEAAAfehIKcFIhQFIieBIicxIiwj/YAhIiejDAP8lzhsAAAAA/yXmHAAAAAD/JcYbAAAAAP8lxhsAAAAA/yXWHAAAAAD/JdYcAAAAAP8l1hwAAAAA/yXWHAAAAAD/JaYbAAAAAP8lphsAAAAA/yWmGwAAAAD/JaYbAAAAAP8lphsAAAAA/yWmGwAAAAD/JaYcAAAAAP8lphwAAAAA/yWWGwAAAAD/JZYbAAAAAP8llhsAAAAA/yWWGwAAAAD/JZYbAAAAAP8llhsAAAAA/yWWGwAAAAD/JZYbAAAAAP8llhsAAAAA/yWWGwAAAAD/JZYbAAAAAP8lThwAAAAA/yWOGwAAAAD/JY4bAAAAAP8lPhwAAAAA/yWGGwAAAAD/JTYcAAAAAP8lNhwAAAAA/yU2HAAAAAD/JW4bAAAAAP8lbhsAAAAA/yVuGwAAAAD/JW4bAAAAAP8lFhwAAAAA/yVmGwAAAAD/JWYbAAAAAP8lZhsAAAAA/yVmGwAAAAD/JX4bAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABGQUlMOiAlcyAoV2luZG93cyAlbHUpCgBGQUlMOiAlcyAoZXh0MmZzICVsbGQpCgBUYXJnZXRlZCByZXN0b3JhdGlvbiBzdG9wcGVkOyB0aGUgc3RhZ2luZyBjb3B5IHJlbWFpbnMgaW5jb21wbGV0ZQBEaXNrIHNlZWsARGlzayB3cml0ZQBEaXNrIHJlYWQAR3JhaW4gZGlyZWN0b3J5IHJhbmdlAFZNREsgcmVhZCByYW5nZQBWTURLIHRvbyBsYXJnZQBQYXJ0aXRpb24gcmVhZCByYW5nZQBQYXJ0aXRpb24gd3JpdGUgcmFuZ2UAQWxsb2NhdGUgdGFyZ2V0ZWQgd3JpdGUgYnVmZmVyAHNlc3Npb24tcmVjb3ZlcnkALnNlc3Npb24tcmVjb3ZlcnktAE9ubHkgb3duZWQgc2Vzc2lvbi1yZWNvdmVyeSBzdGFnaW5nIGNvcGllcyBhcmUgYWxsb3dlZABPcGVuIHRhcmdldGVkIHN0YWdpbmcgZGlzawBLRE1WAFZNREsgbWFnaWMAVk1ESyBnZW9tZXRyeQBleHQ0IG1hZ2ljAFRlbXBsYXRlIG5lZWRzIGpvdXJuYWwvb3JwaGFuIHJlY292ZXJ5IGJlZm9yZSBkaXJlY3QgZWRpdGluZwBsYXVuY2hlci1zZXNzaW9uLWVkaXRvcgAlcwoAT3BlbmluZyBleHQ0AHNlc3Npb24tcmVjb3ZlcnkAT3BlbiBleHQ0IHRocm91Z2ggVk1ESyBhZGFwdGVyACVzCgBSZWFkaW5nIGFsbG9jYXRpb24gbWFwcwBSZWFkIGFsbG9jYXRpb24gbWFwcwAlcwoARGlzayBvcGVuAFBhdGggbWlzc2luZyBwYXJlbnQALwBSZWFkIGlub2RlAFdyaXRlIGlub2RlAE1pc3NpbmcgbGFiZWwgYW5jZXN0b3IALwBUYXJnZXRlZCBzZWN1cml0eS1sYWJlbCBsaW1pdABBbGxvY2F0ZSB0YXJnZXRlZCBsYWJlbHMAT3BlbiBzZWN1cml0eSBsYWJlbABSZWFkIHNlY3VyaXR5IGxhYmVsAHNlY3VyaXR5LnNlbGludXgAR2V0IHNlY3VyaXR5IGxhYmVsAENsb3NlIHNlY3VyaXR5IGxhYmVsAE9wZW4gdGFyZ2V0IGxhYmVscwBSZWFkIHRhcmdldCBsYWJlbHMAc2VjdXJpdHkuc2VsaW51eABTZXQgdGFyZ2V0IGxhYmVsAFdyaXRlIHRhcmdldCBsYWJlbABDbG9zZSB0YXJnZXQgbGFiZWwAVW5saW5rIG9sZCB0ZW1wbGF0ZSBlbnRyeQBGcmVlIG9sZCBleHRlbmRlZCBhdHRyaWJ1dGVzAFJlbGVhc2Ugb2xkIGJsb2NrcwBFeHBhbmQgcGFyZW50IGRpcmVjdG9yeQBDcmVhdGUgYXBwIGRpcmVjdG9yeQBDcmVhdGUgc3ltbGluawBBbGxvY2F0ZSBhcHAgZmlsZQBFeHBhbmQgZmlsZSBwYXJlbnQATGluayBuZXcgYXBwIGZpbGUASW5pdGlhbGl6ZSBhcHAgZmlsZSBpbm9kZQAwMTIzNDU2Nzg5YWJjZGVmQUJDREVGADAxMjM0NTY3ODkATWlzc2luZyBvciBtYWxmb3JtZWQgc291cmNlIGZpbGUgcHJvb2YAT3BlbiBwcmVwYXJlZCBhcHAgZmlsZSByZWFkLW9ubHkAUmVhZCBiYWNrdXAgZmlsZSBzaXplAEJhY2t1cCBmaWxlIGxlbmd0aCBkaWZmZXJzIGZyb20gbWFuaWZlc3QAQ3JlYXRlIGlucHV0IFNIQS0yNTYAT3BlbiBkZXN0aW5hdGlvbiBhcHAgZmlsZQBSZWFkIHByZXBhcmVkIGFwcCBmaWxlAEhhc2ggaW5wdXQgYXBwIGRhdGEAQmFja3VwIGZpbGUgZ3JldyBkdXJpbmcgcmVzdG9yZQBXcml0ZSBhcHAgZmlsZSBjb250ZW50AFNob3J0IGFwcCBmaWxlIHdyaXRlAEluY29tcGxldGUgaW5wdXQgZmlsZSBoYXNoACUwMlgAQmFja3VwIGZpbGUgU0hBLTI1NiBkaWZmZXJzIGZyb20gbWFuaWZlc3QAQ2xvc2UgZGVzdGluYXRpb24gYXBwIGZpbGUAdXNhZ2U6IHNlc3Npb24tZWRpdG9yLmV4ZSB0b29scyBzdGFnZWQudm1kayBvcGVyYXRpb25zIHN0b3BmaWxlCgAlcy50cmFjZQB3YgAlcwoAU3RhcnRpbmcgbmF0aXZlIGhvc3QAYWR2YXBpMzIuZGxsAExvYWQgaW5wdXQgdmVyaWZpY2F0aW9uIHByb3ZpZGVyAENyeXB0QWNxdWlyZUNvbnRleHRBAENyeXB0Q3JlYXRlSGFzaABDcnlwdEhhc2hEYXRhAENyeXB0R2V0SGFzaFBhcmFtAENyeXB0RGVzdHJveUhhc2gASW5pdGlhbGl6ZSBpbnB1dCB2ZXJpZmljYXRpb24AQWxsb2NhdGUgaW5wdXQgYnVmZmVyAGtlcm5lbDMyLmRsbABTZXREbGxEaXJlY3RvcnlBAGN5Z3dpbjEuZGxsAExvYWQgQ3lnd2luAGN5Z3dpbl9kbGxfaW5pdABjeWdleHQyZnMtMi5kbGwATG9hZCBleHQyZnMAZXh0MmZzX29wZW4ATWlzc2luZyBuYXRpdmUgZnVuY3Rpb24gZXh0MmZzX29wZW4AZXh0MmZzX2Nsb3NlAE1pc3NpbmcgbmF0aXZlIGZ1bmN0aW9uIGV4dDJmc19jbG9zZQBleHQyZnNfcmVhZF9iaXRtYXBzAE1pc3NpbmcgbmF0aXZlIGZ1bmN0aW9uIGV4dDJmc19yZWFkX2JpdG1hcHMAZXh0MmZzX25hbWVpAE1pc3NpbmcgbmF0aXZlIGZ1bmN0aW9uIGV4dDJmc19uYW1laQBleHQyZnNfcmVhZF9pbm9kZV9mdWxsAE1pc3NpbmcgbmF0aXZlIGZ1bmN0aW9uIGV4dDJmc19yZWFkX2lub2RlX2Z1bGwAZXh0MmZzX3dyaXRlX2lub2RlX2Z1bGwATWlzc2luZyBuYXRpdmUgZnVuY3Rpb24gZXh0MmZzX3dyaXRlX2lub2RlX2Z1bGwAZXh0MmZzX3dyaXRlX25ld19pbm9kZQBNaXNzaW5nIG5hdGl2ZSBmdW5jdGlvbiBleHQyZnNfd3JpdGVfbmV3X2lub2RlAGV4dDJmc19ta2RpcgBNaXNzaW5nIG5hdGl2ZSBmdW5jdGlvbiBleHQyZnNfbWtkaXIAZXh0MmZzX2V4cGFuZF9kaXIATWlzc2luZyBuYXRpdmUgZnVuY3Rpb24gZXh0MmZzX2V4cGFuZF9kaXIAZXh0MmZzX25ld19pbm9kZQBNaXNzaW5nIG5hdGl2ZSBmdW5jdGlvbiBleHQyZnNfbmV3X2lub2RlAGV4dDJmc19saW5rAE1pc3NpbmcgbmF0aXZlIGZ1bmN0aW9uIGV4dDJmc19saW5rAGV4dDJmc191bmxpbmsATWlzc2luZyBuYXRpdmUgZnVuY3Rpb24gZXh0MmZzX3VubGluawBleHQyZnNfaW5vZGVfYWxsb2Nfc3RhdHMyAE1pc3NpbmcgbmF0aXZlIGZ1bmN0aW9uIGV4dDJmc19pbm9kZV9hbGxvY19zdGF0czIAZXh0MmZzX2lub2RlX2hhc192YWxpZF9ibG9ja3MyAE1pc3NpbmcgbmF0aXZlIGZ1bmN0aW9uIGV4dDJmc19pbm9kZV9oYXNfdmFsaWRfYmxvY2tzMgBleHQyZnNfcHVuY2gATWlzc2luZyBuYXRpdmUgZnVuY3Rpb24gZXh0MmZzX3B1bmNoAGV4dDJmc19mcmVlX2V4dF9hdHRyAE1pc3NpbmcgbmF0aXZlIGZ1bmN0aW9uIGV4dDJmc19mcmVlX2V4dF9hdHRyAGV4dDJmc19zeW1saW5rAE1pc3NpbmcgbmF0aXZlIGZ1bmN0aW9uIGV4dDJmc19zeW1saW5rAGV4dDJmc19maWxlX29wZW4ATWlzc2luZyBuYXRpdmUgZnVuY3Rpb24gZXh0MmZzX2ZpbGVfb3BlbgBleHQyZnNfZmlsZV93cml0ZQBNaXNzaW5nIG5hdGl2ZSBmdW5jdGlvbiBleHQyZnNfZmlsZV93cml0ZQBleHQyZnNfZmlsZV9jbG9zZQBNaXNzaW5nIG5hdGl2ZSBmdW5jdGlvbiBleHQyZnNfZmlsZV9jbG9zZQBleHQyZnNfeGF0dHJzX29wZW4ATWlzc2luZyBuYXRpdmUgZnVuY3Rpb24gZXh0MmZzX3hhdHRyc19vcGVuAGV4dDJmc194YXR0cnNfcmVhZABNaXNzaW5nIG5hdGl2ZSBmdW5jdGlvbiBleHQyZnNfeGF0dHJzX3JlYWQAZXh0MmZzX3hhdHRyc193cml0ZQBNaXNzaW5nIG5hdGl2ZSBmdW5jdGlvbiBleHQyZnNfeGF0dHJzX3dyaXRlAGV4dDJmc194YXR0cnNfY2xvc2UATWlzc2luZyBuYXRpdmUgZnVuY3Rpb24gZXh0MmZzX3hhdHRyc19jbG9zZQBleHQyZnNfeGF0dHJfZ2V0AE1pc3NpbmcgbmF0aXZlIGZ1bmN0aW9uIGV4dDJmc194YXR0cl9nZXQAZXh0MmZzX3hhdHRyX3NldABNaXNzaW5nIG5hdGl2ZSBmdW5jdGlvbiBleHQyZnNfeGF0dHJfc2V0AGV4dDJmc19mcmVlX21lbQBNaXNzaW5nIG5hdGl2ZSBmdW5jdGlvbiBleHQyZnNfZnJlZV9tZW0AJXMKAExpYnJhcmllcyBpbml0aWFsaXplZAByYgBPcGVuIG9wZXJhdGlvbiBwbGFuAA0KAAkACQBPcGVyYXRpb24gJWQAJXMKAE1hbGZvcm1lZCBzZWN1cml0eS1sYWJlbCBwbGFuAE1hbGZvcm1lZCByZW1vdmFsIHBsYW4ATWFsZm9ybWVkIGVudHJ5IHBsYW4AQ2xvc2UgZWRpdGVkIGZpbGVzeXN0ZW0ARmx1c2ggZWRpdGVkIFZNREsAdGFyZ2V0ZWQtdmVyaWZpY2F0aW9uAFJlb3BlbiB0YXJnZXRlZCBjaGFuZ2VzAFZlcmlmeSBsYWJlbCBvcGVuAFZlcmlmeSBsYWJlbCByZWFkAHNlY3VyaXR5LnNlbGludXgAVmVyaWZ5IHN0b3JlZCBsYWJlbABUYXJnZXRlZCBzZWN1cml0eSBsYWJlbCBkaWZmZXJzAEZyZWUgdmVyaWZpY2F0aW9uIHZhbHVlAENsb3NlIHZlcmlmaWNhdGlvbiBsYWJlbABDbG9zZSB2ZXJpZmljYXRpb24AeyJPcGVyYXRpb25zIjolZCwiUmVhZEJ5dGVzIjolbGx1LCJXcml0ZUJ5dGVzIjolbGx1LCJDb21taXRCeXRlcyI6JWxsdSwiRGlydHlDaHVua3MiOiVkLCJDYWNoZUZsdXNoZXMiOiVkLCJWZXJpZmllZElucHV0RmlsZXMiOiVkLCJWZXJpZmllZElucHV0Qnl0ZXMiOiVsbHV9CgAAAAAAADxyAAAAAAAAAAAAAMxzAACscAAAXHMAAAAAAAAAAAAANHUAAMxxAAAAAAAAAAAAAAAAAAAAAAAAAAAAANdzAAAAAAAA5HMAAAAAAADucwAAAAAAAPVzAAAAAAAA/nMAAAAAAAAHdAAAAAAAAA50AAAAAAAAF3QAAAAAAAAgdAAAAAAAACl0AAAAAAAAMnQAAAAAAAA7dAAAAAAAAEV0AAAAAAAAT3QAAAAAAABYdAAAAAAAAGF0AAAAAAAAa3QAAAAAAAB1dAAAAAAAAH90AAAAAAAAiHQAAAAAAACVdAAAAAAAAJ90AAAAAAAAqnQAAAAAAACydAAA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');$temp=$path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
        try{[IO.File]::WriteAllBytes($temp,$bytes);if((Get-FileHash -LiteralPath $temp).Hash -cne $hash){throw 'Targeted editor preparation did not verify.'};if([IO.File]::Exists($path)){[IO.File]::Replace($temp,$path,[NullString]::Value)}else{[IO.File]::Move($temp,$path)}}finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
    }
    return @{Directory=$tools;Editor=$path}
}
function Test-LauncherTemplateAsset {
    param($Disk,[string]$Package,$Entry,$Policy,[string]$Work,[string]$StopPath,$KnownAssets=@{})
    if($Entry.Kind -ne 'File' -or -not $Policy.Candidate([string]$Entry.Path)){return $false}
    $file=Join-Path $Work ('.asset-'+[guid]::NewGuid().ToString('N')+'.tmp')
    try{$hash=$Disk.SaveSessionTreeFile(('data/'+$Package+'/'+$Entry.Path),$file,$StopPath);if($KnownAssets.ContainsKey($hash) -and [long]$KnownAssets[$hash] -eq $Entry.Length){return $true};return $Policy.IsAsset([string]$Entry.Path,$file)}finally{if([IO.File]::Exists($file)){[IO.File]::Delete($file)}}
}
function Get-LauncherBackedUpIds {
    param($Settings)
    $root=Get-DiskBackupRoot $Settings;if(-not [IO.Directory]::Exists($root)){return @()}
    foreach($folder in Get-ChildItem -LiteralPath $root -Directory){$id=0;if($folder.Name -notmatch '^[1-9]\d{0,8}$' -or -not [int]::TryParse($folder.Name,[ref]$id) -or $Settings.ExcludedLdPlayerIds -contains $id){continue};if((Get-DiskBackupEntry $Settings $id)){$id}}
}
function Get-LauncherTemplateAndroidIdentityFiles {
    param($Template,[string[]]$ClonePackages=@())
    Initialize-OfflineDiskNative;$disk=[LauncherOfflineDisk]::new((Join-Path $Template.VmDirectory 'data.vmdk'))
    try{foreach($path in (@('system/users/0/settings_secure.xml','system/users/0/settings_ssaid.xml')+@($ClonePackages|ForEach-Object{'data/'+$_+'/files/cloneSettings.json'}))){
        $bytes=$disk.TryRead($path)
        if($null -ne $bytes){[pscustomobject]@{Path=$path;Length=$bytes.LongLength;Hash=[LauncherSessionFiles]::Hash($bytes)}}
    }}finally{$disk.Dispose()}
}
function Get-LauncherRecoveryMac {
    param($Settings,[int]$Id,[string]$Salt='',[string[]]$AdditionalForbidden=@())
    if($Id -le 0){throw 'Instance restoration requires a non-template ID.'}
    $forbidden=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach($mac in $AdditionalForbidden){if($mac){$null=$forbidden.Add(($mac -replace '[:-]',''))}}
    $folder=Join-Path $Settings.LdPlayerInstallPath 'vms\config'
    foreach($file in @(Get-ChildItem -LiteralPath $folder -Filter 'leidian*.config' -File)){
        if($file.BaseName -notmatch '^leidian(\d+)$' -or [int]$Matches[1] -eq $Id){continue}
        $current=ConvertFrom-Json ([IO.File]::ReadAllText($file.FullName));$mac=([string]$current.'propertySettings.macAddress') -replace '[:-]',''
        if($mac -match '^[A-Fa-f0-9]{12}$'){$null=$forbidden.Add($mac)}
    }
    $seed=[IO.Path]::GetFullPath($Settings.LdPlayerInstallPath).ToLowerInvariant()+'|session-recovery|'+$Id
    $hash=[Security.Cryptography.SHA256]::Create()
    try{for($attempt=0;$attempt -lt 1024;$attempt++){
        $candidateSeed=$seed+$(if($Salt -or $attempt){'|mac|'+$Salt+'|'+$attempt}else{''})
        $hex=[BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($candidateSeed))).Replace('-','')
        $mac='02'+$hex.Substring(16,10)
        if(-not $forbidden.Contains($mac)){return $mac}
    }}finally{$hash.Dispose()}
    throw 'Could not assign a unique emulator MAC address.'
}
function Get-LauncherSessionFileNames {return @('Cookies','prefs.xml','appStorage.json')}
function Get-LauncherSessionBackupBytes {
    param($Entry)
    if(Test-LauncherNativeBackup $Entry){return [long]$Entry.Manifest.ArchiveBytes};return (Get-LauncherLegacySessionBackupBytes $Entry)
}
function Get-LauncherSessionCoreBackupPath {
    param($Backup,[string]$Package,[string]$Name)
    $relative=[string]$Backup.Manifest.Apps.$Package.Files.$Name.BackupName;if(-not $relative){$relative=$Name}
    Assert-LauncherSessionRelativePath $relative
    $path=Join-Path $Backup.Directory "$Package/$relative";Assert-LauncherManagedPath $path $Backup.Directory;return $path
}
function Ensure-LauncherMissingInstanceRecovery {
    param($Settings)
    $vms=Join-Path $Settings.LdPlayerInstallPath 'vms'
    foreach($id in Get-LauncherBackedUpIds $Settings){
        if(-not (Test-LauncherServerGroupId $Settings $id)){continue};$root=Join-Path $vms "leidian$id";$config=Join-Path $vms "config/leidian$id.config";$vm=Join-Path $root 'leidian.vbox'
        if(-not @(@((Join-Path $root 'data.vmdk'),(Join-Path $root 'sdcard.vmdk'),$vm,$config)|Where-Object{-not [IO.File]::Exists($_)}).Count){continue}
        Assert-LauncherManagedPath $root $vms;[IO.Directory]::CreateDirectory($root)|Out-Null;Write-LauncherInstanceRestorationRequest $Settings $id 'Live instance files are missing; restoring its saved backup.'
        $inventory=Get-BootInventory $Settings;$row=$inventory[$id];if($row -and ($row.ProcessId -gt 0 -or $row.AndroidStarted -or $row.UiProcessId -gt 0 -or $row.VmProcessId -gt 0)){continue};if(@(Get-InstanceRestorationHostProcesses $Settings $id @() $inventory).Count){continue}
        if(-not [IO.File]::Exists($config) -or -not [IO.File]::Exists($vm)){$cache=Get-LauncherIdentityCache $Settings;$plan=New-LauncherCachedRestorationPlan $Settings $id $cache '' '' ([guid]::NewGuid().ToString('N'));if(-not [IO.File]::Exists($config)){Write-ReplacementTextFile $config $plan.ConfigText $vms};if(-not [IO.File]::Exists($vm)){Write-ReplacementTextFile $vm $plan.VmText $vms}}
        Write-Host "LDPlayer $id : missing files; instance restoration queued."
    }
}
function Invoke-LauncherTargetedSessionRestore {
    param($Settings,[string]$DiskPath,$Backup,$Plan,[string]$Work,[string]$StopPath)
    Initialize-OfflineDiskNative;$tools=Initialize-LauncherTargetedEditor $Settings $StopPath
    $records=[Collections.Generic.List[object]]::new();$remove=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal);$dirs=@{};$policy=$null;$disk=[LauncherOfflineDisk]::new($DiskPath)
    try{
        $issues=@(Get-OfflineBackupPackageIssues $disk $Settings.GamePackages);if($issues.Count){throw ('Template 0: '+($issues -join '; '))}
        foreach($package in $Settings.GamePackages){
            $root='data/'+$package;$owner=$disk.ImportOwners($package);$expanded=Test-LauncherExpandedSessionBackup $Backup
            $strict=Test-LauncherCurrentSessionBackup $Backup
            $knownAssets=@{};if($strict){foreach($proof in @($Backup.Manifest.Apps.$package.ExcludedAssets)){if($proof){$knownAssets[[string]$proof.Sha256]=[long]$proof.Length}}}
            $tree=@{};foreach($entry in @($(if($strict){$disk.SessionTree($package)}else{$disk.SessionTree($package,(Get-LauncherSessionAssetPattern))}))){$tree[$entry.Path]=$entry}
            if($strict){
                $templateCookie=$disk.TryRead($root+'/app_webview/Default/Cookies');$session='';$cookieFile=Join-Path $Work ('.cookie-'+[guid]::NewGuid().ToString('N')+'.tmp')
                try{if($templateCookie){try{$session=[LauncherSessionFiles]::ConsolidateCookies($templateCookie,$disk.TryRead($root+'/app_webview/Default/Cookies-wal'),$disk.TryRead($root+'/app_webview/Default/Cookies-journal'),$cookieFile)}catch{if($_.Exception.GetBaseException().Message -notlike '*no .ROBLOSECURITY value*'){throw}}}}finally{if([IO.File]::Exists($cookieFile)){[IO.File]::Delete($cookieFile)}}
                $policy=New-LauncherStrictAssetPolicy $Settings $session
            }
            $desired=@{}
            foreach($entry in @(Get-LauncherSessionBackupFilePlan $Backup $package)){
                if($Plan.KeepTemplateCloneSettings -and $entry.RelativePath -ceq 'files/cloneSettings.json'){continue}
                $path=$root+'/'+$entry.RelativePath;$desired[$entry.RelativePath]=$entry
                if($entry.Kind -eq 'Directory'){$dirs[$path]=@{Uid=$owner[0];Gid=$owner[1];Mode=$entry.Mode};continue}
                $file='';if($entry.Kind -eq 'File'){
                    $file=Join-Path $Backup.Directory "$package/$($entry.BackupName)";Assert-LauncherManagedPath $file $Backup.Directory
                    if(([IO.FileInfo]$file).Length -ne $entry.Length -or $entry.Sha256 -notmatch '^[A-Fa-f0-9]{64}$'){throw 'Saved app-data file has invalid source metadata.'}
                }else{Assert-LauncherSessionRelativePath $entry.Link}
                $mode=if($expanded){$entry.Mode}elseif($tree.ContainsKey($entry.RelativePath)){$tree[$entry.RelativePath].Mode}else{384}
                $parent=$path.Substring(0,$path.LastIndexOf('/'));while(-not $disk.ImportPathExists($parent)){if(-not $dirs.ContainsKey($parent)){$dirs[$parent]=@{Uid=$owner[0];Gid=$owner[1];Mode=448}};$parent=$parent.Substring(0,$parent.LastIndexOf('/'))}
                $records.Add(@{Path=$path;Input=$file;Hash=$entry.Sha256;Length=$entry.Length;Mode=$mode;Uid=$owner[0];Gid=$owner[1];Modified=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds();Kind=$entry.Kind;Link=$entry.Link})
            }
            if($expanded){foreach($relative in $tree.Keys){
                $entry=$tree[$relative];if($entry.Kind -eq 'Directory' -or ($Plan.KeepTemplateCloneSettings -and $relative -ceq 'files/cloneSettings.json')){continue}
                if($strict){if(-not $desired.ContainsKey($relative) -and (Test-LauncherTemplateAsset $disk $package $entry $policy $Work $StopPath $knownAssets)){continue}}elseif(Test-LauncherSessionAssetPath $relative){continue}
                $null=$remove.Add($root+'/'+$relative)
            }}
            if($policy){$policy.Configure('','','');$policy=$null}
            foreach($suffix in @('-wal','-shm','-journal')){$path=$root+'/app_webview/Default/Cookies'+$suffix;if($disk.ImportPathExists($path)){$null=$remove.Add($path)}}
            foreach($relative in $desired.Keys){if($tree.ContainsKey($relative) -and $tree[$relative].Kind -eq 'Directory' -and $desired[$relative].Kind -ne 'Directory'){throw 'Template directory conflicts with a saved app-data file. No edited copy was installed.'}}
        }
        Test-LauncherCopiedAndroidIdentityFiles $disk $Plan.IdentityFiles
        $lines=[Collections.Generic.List[string]]::new()
        foreach($dir in @($dirs.Keys|Sort-Object {$_.Split('/').Count})){ $lines.Add("S`t/"+$dir) }
        foreach($record in $records){$lines.Add("S`t/"+$record.Path)}
        foreach($record in $records){if($disk.ImportPathExists($record.Path)){$null=$remove.Add($record.Path)}}
        foreach($path in @($remove|Sort-Object {$_.Split('/').Count} -Descending)){$lines.Add("R`t/"+$path)}
        foreach($dir in @($dirs.Keys|Sort-Object {$_.Split('/').Count})){ $lines.Add((@('D',('/'+$dir),$dirs[$dir].Mode,$dirs[$dir].Uid,$dirs[$dir].Gid,[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) -join "`t")) }
        foreach($record in $records){$row=@($(if($record.Kind -eq 'Link'){'L'}else{'F'}),('/'+$record.Path),$record.Mode,$record.Uid,$record.Gid,$record.Modified,$(if($record.Kind -eq 'Link'){$record.Link}else{$record.Input}));if($record.Kind -eq 'File'){$row+=@($record.Hash,$record.Length)};foreach($value in $row){if([string]$value -match '[\r\n\t]'){throw 'Unsupported targeted edit path.'}};$lines.Add(($row -join "`t"))}
    }finally{if($policy){$policy.Configure('','','')};$disk.Dispose()}
    $ops=Join-Path $Work 'session-edits.tsv';[IO.File]::WriteAllText($ops,($lines -join "`n")+"`n",[Text.UTF8Encoding]::new($false))
    $result=Invoke-LauncherOfflineTool $tools.Editor @($tools.Directory,$DiskPath,$ops,$StopPath) $Work $StopPath
    if($result.ExitCode){throw ('Targeted app-data editing failed: '+$result.Error.Trim())}
    $inputProof=ConvertFrom-Json $result.Output
    $inputFiles=@($records|Where-Object Kind -eq 'File');$inputBytes=0L;foreach($inputFile in $inputFiles){$inputBytes+=$inputFile.Length}
    if($null -eq $inputProof.VerifiedInputFiles -or [int]$inputProof.VerifiedInputFiles -ne $inputFiles.Count -or [long]$inputProof.VerifiedInputBytes -ne $inputBytes){throw 'The editor did not verify every restored input file.'}
    $writtenPaths=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal);foreach($record in $records){$null=$writtenPaths.Add($record.Path)}
    $absent=@($remove|Where-Object{-not $writtenPaths.Contains($_)})
    $all=[Collections.Generic.List[object]]::new();foreach($record in $records){$all.Add($record)}
    foreach($path in $dirs.Keys){$all.Add(@{Path=$path;Kind='Directory';Mode=$dirs[$path].Mode;Uid=$dirs[$path].Uid;Gid=$dirs[$path].Gid;Length=0;Hash='';Link=''})}
    Test-LauncherRestoredSessionFiles $Settings $DiskPath $Backup $all.ToArray() $absent $Plan.IdentityFiles
    return @{Records=$all.ToArray();Removed=$absent;IdentityFiles=$Plan.IdentityFiles;VerifiedInputFiles=$inputProof.VerifiedInputFiles;VerifiedInputBytes=$inputProof.VerifiedInputBytes;StagedVerified=$true}
}
function Get-LauncherRecoveryPaths {
    param($Settings)
    $directory=Get-LauncherConfigRoot $Settings.ConfigFilePath
    $root=if($Settings.RestoreStateDirectory){$Settings.RestoreStateDirectory}else{Join-Path $directory 'restore'}
    return @{State=(Join-Path $root 'instance-restorations');History=(Join-Path $directory 'instance-replacements.json')}
}
function Remove-LauncherSessionRecoveryStage {
    param([string]$Path,[string]$Root)
    if(-not $Path){return};Assert-LauncherManagedPath $Path $Root
    if([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($Path)) -ine [IO.Path]::GetFullPath($Root) -or [IO.Path]::GetFileName($Path) -notmatch '^\.session-recovery-[a-f0-9]{32}$'){throw 'Unexpected targeted-recovery stage path.'}
    if([IO.Directory]::Exists($Path)){foreach($item in Get-ChildItem -LiteralPath $Path -Recurse -Force){Assert-LauncherManagedPath $item.FullName $Root};[IO.Directory]::Delete($Path,$true)}
}
function New-LauncherSessionTemplatePlan {
    param($Settings,[int]$Id,[switch]$KeepTemplateMac)
    $template=Get-LauncherTemplateFiles $Settings
    $configuration=ConvertFrom-Json ([IO.File]::ReadAllText($template.ConfigFile));if($configuration.'basicSettings.standaloneSysVmdk'){throw 'Instance restoration requires the shared-system LDPlayer template layout.'}
    $identity=Get-LauncherRecoveryIdentity $Settings $Id $configuration -KeepTemplateMac:$KeepTemplateMac
    $configuration|Add-Member NoteProperty 'propertySettings.macAddress' $identity.Mac -Force
    $configuration|Add-Member NoteProperty 'basicSettings.rootMode' $false -Force;$configuration|Add-Member NoteProperty 'basicSettings.autoRun' $false -Force;$configuration|Add-Member NoteProperty 'statusSettings.playerName' "LDPlayer-$Id" -Force
    $xml=[xml]::new();$xml.XmlResolver=$null;$xml.PreserveWhitespace=$true;$xml.Load($template.VmFile)
    $machine=$xml.SelectSingleNode('//*[local-name()="Machine"]');if(-not $machine -or $machine.name -cne 'leidian0'){throw 'Template 0 VM registration has an unexpected ID.'}
    $sourceMacs=@($machine.SelectNodes('.//*[local-name()="Adapter"]')|ForEach-Object{[string]$_.MACAddress})
    if(-not $KeepTemplateMac -and $sourceMacs -contains $identity.Mac){$identity.Mac=Get-LauncherRecoveryMac $Settings $Id -AdditionalForbidden $sourceMacs;$configuration|Add-Member NoteProperty 'propertySettings.macAddress' $identity.Mac -Force}
    $sourceData=(Get-TemplateDiskDescriptor (Join-Path $template.VmDirectory 'data.vmdk')).Uuid;$sourceSd=(Get-TemplateDiskDescriptor (Join-Path $template.VmDirectory 'sdcard.vmdk')).Uuid
    if($sourceData -ieq $sourceSd){throw 'Template data and SD disks have duplicate identifiers.'}
    $dataUuid=Get-TemplateTargetUuid $sourceData 0 $Id;$sdUuid=Get-TemplateTargetUuid $sourceSd 0 $Id;$vmUuid=Get-TemplateTargetUuid $machine.uuid.Trim('{}') 0 $Id
    $machine.SetAttribute('name',"leidian$Id");$machine.SetAttribute('uuid',"{$vmUuid}")
    foreach($disk in $xml.SelectNodes('//*[local-name()="HardDisk"]')){
        $name=[IO.Path]::GetFileName([string]$disk.location)
        if($name -in @('data.vmdk','sdcard.vmdk')){$old=$disk.uuid.Trim('{}');$uuid=if($name -eq 'data.vmdk'){$dataUuid}else{$sdUuid};$disk.SetAttribute('uuid',"{$uuid}");$disk.SetAttribute('location',$name);foreach($image in $xml.SelectNodes('//*[local-name()="Image"]')){if($image.uuid.Trim('{}') -ieq $old){$image.SetAttribute('uuid',"{$uuid}")}}}
        elseif($disk.type -cne 'Readonly' -or [IO.Path]::GetFullPath([string]$disk.location) -ine (Join-Path $Settings.LdPlayerInstallPath 'system.vmdk')){throw 'Template references an unsupported disk.'}
    }
    $adapters=@($machine.SelectNodes('.//*[local-name()="Adapter"]'));$forbidden=@($adapters|ForEach-Object{[string]$_.MACAddress})+@($identity.Mac);$adapterMacs=@{}
    foreach($adapter in $adapters){
        if($KeepTemplateMac){$mac=[string]$adapter.MACAddress}
        else{$mac=if($adapter.slot -eq '0'){$identity.Mac}else{Get-LauncherRecoveryMac $Settings $Id -Salt ('adapter-'+$adapter.slot) -AdditionalForbidden $forbidden};$adapter.SetAttribute('MACAddress',$mac)}
        $adapterMacs[[string]$adapter.slot]=$mac;$forbidden+=@($mac)
    }
    $vmText=$xml.OuterXml -replace '(?i)leidian0(?=[\\/."\s]|$)',("leidian$Id")
    $configText=($configuration|ConvertTo-Json -Depth 40) -replace '(?i)leidian0(?=[\\/."\s]|$)',("leidian$Id")
    return @{Template=$template;Id=$Id;DataUuid=$dataUuid;SdUuid=$sdUuid;VmUuid=$vmUuid;Identity=$identity;IdentityFiles=@(Get-LauncherTemplateAndroidIdentityFiles $template -ClonePackages:$(if($KeepTemplateMac){@($Settings.GamePackages)}else{@()}));AdapterMacs=$adapterMacs;VmText=$vmText;ConfigText=$configText;KeepTemplateCloneSettings=[bool]$KeepTemplateMac}
}
function Test-LauncherExpandedSessionBackup {
    param($Backup)
    return ($Backup -and [int]$Backup.Manifest.Version -eq 4 -and $Backup.Manifest.Profile -cin @('NonAssetAppDataV1','StrictAssetAppDataV2'))
}
function Remove-LauncherLegacyBackupFiles {
    param($Settings,[int]$Id)
    $root=Get-DiskBackupRoot $Settings;$directory=Join-Path $root "$Id";Assert-LauncherManagedPath $directory $root
    $obsolete=@('data.vmdk','sdcard.vmdk','leidian.config','leidian.vbox','progress.json','handoff.json')
    if(-not @($obsolete|Where-Object{[IO.File]::Exists((Join-Path $directory $_))}).Count){return}
    $backup=Get-DiskBackupEntry $Settings $Id -Verify;if(-not (Test-LauncherExpandedSessionBackup $backup)){return}
    foreach($name in $obsolete){$file=Join-Path $backup.Directory $name;Assert-LauncherManagedPath $file $root;if([IO.File]::Exists($file)){[IO.File]::Delete($file)}}
}
function Get-LauncherSessionRelativePath {
    param([string]$Name)
    switch -CaseSensitive ($Name){'Cookies'{'app_webview/Default/Cookies'}'prefs.xml'{'shared_prefs/prefs.xml'}'appStorage.json'{'files/appData/LocalStorage/appStorage.json'}default{throw 'Unknown session backup file.'}}
}
function Get-LauncherSessionBackupFilePlan {
    param($Backup,[string]$Package)
    if(Test-LauncherExpandedSessionBackup $Backup){
        foreach($entry in @($Backup.Manifest.Apps.$Package.Entries)){
            $path=[string]$entry.RelativePath;Assert-LauncherSessionRelativePath $path
            if($Backup.Manifest.Profile -ceq 'NonAssetAppDataV1' -and (Test-LauncherSessionAssetPath $path)){throw 'A game-asset path is present in the legacy non-asset backup manifest.'}
            if($entry.Kind -notin @('File','Directory','Link')){throw 'Unsupported saved app-data entry type.'}
            $name=[string]$entry.BackupName;if($entry.Kind -eq 'File'){Assert-LauncherSessionRelativePath $name}
            [pscustomobject]@{RelativePath=$path;BackupName=$name;Length=[long]$entry.Length;Sha256=[string]$entry.Sha256;Mode=[int]$entry.Mode;Kind=[string]$entry.Kind;Link=[string]$entry.Link}
        }
        return
    }
    foreach($name in Get-LauncherSessionFileNames){$entry=$Backup.Manifest.Apps.$Package.Files.$name;[pscustomobject]@{RelativePath=(Get-LauncherSessionRelativePath $name);BackupName=$name;Length=[long]$entry.Length;Sha256=$entry.Sha256;Mode=384;Kind='File';Link=''}}
}

function Read-LauncherPiaAssignment {
    param($Settings=$Config,[int]$Id=$InstanceIndex)
    if($Id -lt 0){throw 'Invalid emulator ID for VPN assignment.'}
    return (Get-LauncherPiaSavedAssignments $Settings|Where-Object{$_.EmulatorId -eq $Id}|Select-Object -First 1)
}
function Complete-LauncherPiaReconnect {
    param([string]$Token)
    if(-not $Token){return}
    $held=Enter-LauncherPiaAssignmentLock $Config
    try{
        $pending=Read-LauncherPiaReconnect
        if(-not $pending){return}
        if($pending.Token -cne $Token){throw 'The pending VPN reconnect changed. Its flag was kept.'}
        if(-not (Read-LauncherPiaAssignment)){throw 'VPN assignment is not saved. Its reconnect flag was kept.'}
        [IO.File]::Delete((Get-LauncherPiaReconnectPath))
    }finally{if($held){$held.ReleaseMutex();$held.Dispose()}}
}
function Read-LauncherPiaAssignmentFile {
    param($Settings=$Config)
    $path=Get-LauncherPiaAssignmentPath $Settings 0
    Assert-LauncherManagedPath $path (Get-DiskBackupRoot $Settings)
    if(-not [IO.File]::Exists($path)){return @{Version=2;Assignments=@()}}
    try{
        if((Get-Item -LiteralPath $path).Length -gt 33554432){throw 'Oversized assignment list.'}
        $store=ConvertFrom-Json ([IO.File]::ReadAllText($path));$ids=[Collections.Generic.HashSet[int]]::new()
        if($store.Version -ne 2 -or $null -eq $store.Assignments){throw 'Invalid assignment list format.'}
        foreach($record in @($store.Assignments)){
            $id=0;if(-not [int]::TryParse([string]$record.EmulatorId,[ref]$id) -or -not $ids.Add($id)){throw 'Invalid or repeated emulator ID.'}
            Assert-LauncherPiaAssignmentRecord $record $id
        }
        return $store
    }catch{throw ('Saved VPN assignment list is invalid. It was kept; no assignments were changed. '+$_.Exception.GetBaseException().Message)}
}
function Get-LauncherPiaSavedAssignments {
    param($Settings=$Config)
    $held=Enter-LauncherPiaAssignmentLock $Settings
    try{
        $store=Read-LauncherPiaAssignmentFile $Settings;$records=@($store.Assignments)
        $directory=[IO.Path]::GetDirectoryName((Get-LauncherPiaAssignmentPath $Settings 0));$legacy=@()
        if([IO.Directory]::Exists($directory)){$legacy=@(Get-ChildItem -LiteralPath $directory -Filter '*.json' -File|Where-Object{$_.Name -cne 'assignments.json'})}
        foreach($file in $legacy){
            $id=0;if($file.BaseName -cnotmatch '^(?:0|[1-9][0-9]*)$' -or -not [int]::TryParse($file.BaseName,[ref]$id)){throw 'An invalid VPN assignment filename was kept for inspection.'}
            Assert-LauncherManagedPath $file.FullName (Get-DiskBackupRoot $Settings)
            if($file.Length -gt 16384){throw "Saved VPN assignment for LDPlayer $id is oversized. Existing files were kept."}
            $record=ConvertFrom-Json ([IO.File]::ReadAllText($file.FullName));Assert-LauncherPiaAssignmentRecord $record $id
            $existing=@($records|Where-Object{$_.EmulatorId -eq $id})
            if($existing.Count){foreach($key in @('Country','LocationId','LocationName','PublicIp','CreatedUtc','VerifiedUtc')){if([string]$existing[0].$key -cne [string]$record.$key){throw "Conflicting VPN assignments for LDPlayer $id were kept for inspection."}}}
            else{$records+=@($record)}
        }
        if($legacy.Count){
            Write-LauncherPiaAssignments $Settings $records
            foreach($file in $legacy){[IO.File]::Delete($file.FullName)}
        }
        return $records
    }finally{$held.ReleaseMutex();$held.Dispose()}
}
function Enter-LauncherPiaAssignmentLock {
    param($Settings=$Config)
    $path=Get-LauncherPiaLocationClaimPath $Settings
    $hash=[Security.Cryptography.SHA256]::Create()
    try{$key=([BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($path.ToLowerInvariant())))).Replace('-','')}finally{$hash.Dispose()}
    $mutex=[Threading.Mutex]::new($false,('Local\Launcher.PiaLocations.'+$key));$held=$false
    try{
        while(-not $held){if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while saving VPN assignment.')};try{$held=$mutex.WaitOne(200)}catch [Threading.AbandonedMutexException]{$held=$true}}
        return $mutex
    }catch{$mutex.Dispose();throw}
}
function Read-LauncherPiaReconnect {
    param($Settings=$Config,[int]$Id=$InstanceIndex)
    $path=Get-LauncherPiaReconnectPath $Settings $Id
    if(-not [IO.File]::Exists($path)){return $null}
    try{
        $record=ConvertFrom-Json ([IO.File]::ReadAllText($path))
        if($record.Version -ne 1 -or $record.EmulatorId -ne $Id -or $record.Token -notmatch '^[a-f0-9]{32}$'){throw 'Invalid reconnect record.'}
        return $record
    }catch{throw "Pending VPN reconnect for LDPlayer $Id is invalid. The file was kept."}
}
function Save-LauncherPiaSuccessfulAssignment {
    param([string]$LocationName,[string]$PublicIp,[string]$CaptureToken)
    $PublicIp=ConvertTo-LauncherPiaPublicIp $PublicIp
    $catalog=if($Config.PiaAllLocations){$Config.PiaAllLocations}else{$Config.PiaLocations}
    $location=@($catalog|Where-Object{$_.Name -ceq $LocationName -and (-not $script:PiaSelectedLocationId -or $_.Id -ceq $script:PiaSelectedLocationId)})
    if($location.Count -ne 1){throw 'The connected PIA location could not be identified. VPN assignment was not saved.'}
    $country=[string]$location[0].Country
    if($country -cnotmatch '^[A-Z]{2}$'){throw 'The connected PIA location has no valid country. VPN assignment was not saved.'}
    $inventory=Get-BootInventory $Config -AllowUnavailable
    $owner=$inventory[[int]$InstanceIndex]
    if(-not $owner -or $owner.ProcessId -le 0 -or $owner.ProcessId -ne $script:AppDataBootIdentity){throw [TimeoutException]::new('The emulator restarted before its VPN connection could be saved.')}
    $mutex=Enter-LauncherPiaAssignmentLock
    try{
        $capture=if($CaptureToken){Read-LauncherPiaCaptureRequest}else{$null}
        if($CaptureToken -and (-not $capture -or $capture.Token -cne $CaptureToken)){throw 'The save-current-VPN flag changed. The assignment was kept.'}
        $saved=Read-LauncherPiaAssignment
        if($saved -and $saved.LocationId -cne $location[0].Id -and -not $capture){throw 'The current PIA connection does not match the saved assignment. The assignment was kept.'}
        $all=@(Get-LauncherPiaSavedAssignments)
        if(@($all|Where-Object{$_.EmulatorId -ne $InstanceIndex -and $_.PublicIp -ceq $PublicIp}).Count){return $false}
        if(@($all|Where-Object{$_.EmulatorId -ne $InstanceIndex -and $_.LocationId -ceq $location[0].Id}).Count){return $false}
        $claimPath=Get-LauncherPiaLocationClaimPath;$claims=@()
        if([IO.File]::Exists($claimPath)){
            $registry=ConvertFrom-Json ([IO.File]::ReadAllText($claimPath));if($registry.Version -ne 1){throw 'PIA reservation metadata is invalid.'}
            $claims=@(foreach($claim in @($registry.Claims)){$row=$inventory[[int]$claim.EmulatorId];if($row -and $row.ProcessId -gt 0 -and @($row.ProcessId,$row.UiProcessId,$row.VmProcessId) -contains [long]$claim.Boot){$claim}})
        }
        if(@($claims|Where-Object{$_.EmulatorId -ne $InstanceIndex -and ($_.PublicIp -ceq $PublicIp -or $_.LocationId -ceq $location[0].Id)}).Count){return $false}
        $claims=@($claims|Where-Object{$_.EmulatorId -ne $InstanceIndex})+@(@{EmulatorId=$InstanceIndex;Boot=$script:AppDataBootIdentity;Country=$country;LocationId=[string]$location[0].Id;LocationName=$LocationName;PublicIp=$PublicIp})
        $null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($claimPath))
        Write-TemplateStageManifest $claimPath @{Version=1;Claims=$claims}
        $record=@{Version=1;EmulatorId=$InstanceIndex;Country=$country;LocationId=[string]$location[0].Id;LocationName=$LocationName;PublicIp=$PublicIp;CreatedUtc=$(if($saved){[string]$saved.CreatedUtc}else{[datetime]::UtcNow.ToString('o')});VerifiedUtc=[datetime]::UtcNow.ToString('o')}
        Write-LauncherPiaAssignments $Config (@($all|Where-Object{$_.EmulatorId -ne $InstanceIndex})+@($record))
        $confirmed=Read-LauncherPiaAssignment
        if($confirmed.LocationId -cne $record.LocationId -or $confirmed.PublicIp -cne $PublicIp){throw 'The saved VPN assignment did not verify.'}
        if($capture){[IO.File]::Delete((Get-LauncherPiaCapturePath))}
        return $true
    }finally{$mutex.ReleaseMutex();$mutex.Dispose()}
}
function Reject-LauncherUnassignedPiaLocation {
    param([string]$Location)
    if(-not $script:PiaRejected){$script:PiaRejected=@{}}
    $locations=@($Config.PiaLocations|Where-Object{-not $_.Offline})
    foreach($entry in $locations){if($entry.Name -ceq $Location){$script:PiaRejected[[string]$entry.Id]=$true}}
    if(-not @($locations|Where-Object{-not $script:PiaRejected.ContainsKey([string]$_.Id)}).Count){
        $script:PiaRejected=@{}
        if($locations.Count -gt 1){foreach($entry in $locations){if($entry.Name -ceq $Location){$script:PiaRejected[[string]$entry.Id]=$true}}}
    }
}
function Get-LauncherPiaReconnectPath {
    param($Settings=$Config,[int]$Id=$InstanceIndex)
    $directory=[IO.Path]::GetDirectoryName((Get-LauncherPiaAssignmentPath $Settings $Id))
    return (Join-Path $directory ("pending/$Id.json"))
}
function Get-LauncherUnassignedPiaCandidate {
    if(-not $script:PiaRejected){$script:PiaRejected=@{}}
    if($script:PiaReservedNext){$reserved=$script:PiaReservedNext;$script:PiaReservedNext=$null;if($reserved.Boot -eq $script:AppDataBootIdentity -and $reserved.Country -ceq $Config.PiaServerGroup -and $reserved.Location -and $reserved.Location.Id -and $reserved.Location.Name){return $reserved.Location}}
    $available=@(Get-LauncherPiaAvailableLocations $Config|Where-Object{-not $script:PiaRejected.ContainsKey([string]$_.Id)})
    if(-not $available.Count){throw [TimeoutException]::new('No cached locations from the chosen group appeared in PIA search.')}
    $path=Get-LauncherPiaLocationClaimPath
    $inventory=Get-BootInventory -Settings $Config -AllowUnavailable
    if($null -eq $inventory -or -not $inventory.Count){throw [TimeoutException]::new('Emulator inventory is unavailable while reserving a unique PIA location.')}
    $hash=[Security.Cryptography.SHA256]::Create()
    try{$key=([BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($path.ToLowerInvariant())))).Replace('-','')}finally{$hash.Dispose()}
    $mutex=[Threading.Mutex]::new($false,('Local\Launcher.PiaLocations.'+$key));$held=$false
    try{
        while(-not $held){
            if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while reserving a PIA location.')}
            try{$held=$mutex.WaitOne(200)}catch [Threading.AbandonedMutexException]{$held=$true}
        }
        $claims=@()
        if([IO.File]::Exists($path)){
            try{$saved=ConvertFrom-Json ([IO.File]::ReadAllText($path));if($saved.Version -ne 1){throw 'Invalid claim version.'};$claims=@($saved.Claims)}
            catch{throw 'PIA location reservations could not be read. Existing reservations were kept; no location was reused.'}
        }
        $null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        $claims=@(foreach($claim in $claims){
            $row=$inventory[[int]$claim.EmulatorId]
            if($row -and $row.ProcessId -gt 0 -and ([int]$claim.EmulatorId -eq $InstanceIndex -or @($row.ProcessId,$row.UiProcessId,$row.VmProcessId) -contains [long]$claim.Boot)){$claim.Boot=[long]$row.ProcessId;$claim}
        })
        $owner=$inventory[[int]$InstanceIndex]
        if(-not $owner -or $owner.ProcessId -le 0 -or ($script:AppDataBootIdentity -gt 0 -and $owner.ProcessId -ne $script:AppDataBootIdentity)){throw [TimeoutException]::new('The emulator closed or restarted before a PIA location could be reserved.')}
        $savedLocations=@(Get-LauncherPiaSavedAssignments $Config|Where-Object{$_.EmulatorId -ne $InstanceIndex}|ForEach-Object{[string]$_.LocationId})
        $available=@($available|Where-Object{$savedLocations -cnotcontains [string]$_.Id})
        $others=@($claims|Where-Object{[int]$_.EmulatorId -ne $InstanceIndex})
        $busy=@($others|ForEach-Object{[string]$_.LocationId})
        $free=@($available|Where-Object{$busy -cnotcontains [string]$_.Id})
        if(-not $free.Count){
            $script:PiaWaitingForLocation=$true
            if($script:BootRequestRecord){Set-BootRequestPhase Failed}
            Write-FlowStatus 'All PIA locations in this group are in use. Waiting for a free location.' -Key PiaLocationWait -Emulator
            $wait=[OperationCanceledException]::new('Waiting for an unused PIA location.');$wait.Data['PoolNeedsSetup']=$true;throw $wait
        }
        $previous=@($claims|Where-Object{[int]$_.EmulatorId -eq $InstanceIndex}|ForEach-Object{[string]$_.LocationId})
        $location=@($free|Where-Object{$previous -ccontains [string]$_.Id})|Select-Object -First 1
        if(-not $location){$location=Get-Random -InputObject $free}
        $claims=@($claims|Where-Object{[int]$_.EmulatorId -ne $InstanceIndex})
        $claims+=@{EmulatorId=[int]$InstanceIndex;Boot=[long]$owner.ProcessId;Country=[string]$location.Country;LocationId=[string]$location.Id;LocationName=[string]$location.Name}
        Write-TemplateStageManifest $path @{Version=1;Claims=@($claims)}
        $script:PiaWaitingForLocation=$false
        return $location
    }finally{if($held){$mutex.ReleaseMutex()};$mutex.Dispose()}
}
function Assert-LauncherPiaAssignmentRecord {
    param($Record,[int]$Id)
    if($Id -lt 0 -or $Record.Version -ne 1 -or [string]$Record.EmulatorId -cne [string]$Id -or $Record.Country -cnotmatch '^[A-Z]{2}$' -or $Record.LocationId -notmatch '^[A-Za-z0-9_.-]{1,120}$' -or -not $Record.LocationName -or $Record.LocationName.Length -gt 160 -or $Record.LocationName -match '[\x00-\x1f]'){throw "Invalid VPN assignment for LDPlayer $Id."}
    $null=ConvertTo-LauncherPiaPublicIp ([string]$Record.PublicIp)
}

function Write-LauncherPiaAssignments {
    param($Settings,$Assignments)
    $records=@($Assignments|Sort-Object {[int]$_.EmulatorId});$ids=[Collections.Generic.HashSet[int]]::new()
    foreach($record in $records){
        $id=0;if(-not [int]::TryParse([string]$record.EmulatorId,[ref]$id) -or -not $ids.Add($id)){throw 'Invalid or repeated VPN assignment ID.'}
        Assert-LauncherPiaAssignmentRecord $record $id
    }
    $path=Get-LauncherPiaAssignmentPath $Settings 0;$null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
    Write-TemplateStageManifest $path @{Version=2;Assignments=$records}
    $confirmed=Read-LauncherPiaAssignmentFile $Settings
    if(@($confirmed.Assignments).Count -ne $records.Count){throw 'The VPN assignment list did not verify.'}
    foreach($record in $records){
        $copy=@($confirmed.Assignments|Where-Object{$_.EmulatorId -eq $record.EmulatorId})[0]
        foreach($key in @('Version','EmulatorId','Country','LocationId','LocationName','PublicIp','CreatedUtc','VerifiedUtc')){if([string]$copy.$key -cne [string]$record.$key){throw 'The VPN assignment list did not verify.'}}
    }
}
function Get-LauncherPiaAssignmentPath {
    param($Settings=$Config,[int]$Id=$InstanceIndex)
    if($Id -lt 0){throw 'Invalid emulator ID for VPN assignment.'}
    return (Join-Path (Get-DiskBackupRoot $Settings) 'vpn-assignments\assignments.json')
}
function Get-LauncherPiaPublicIp {
    try{
        Initialize-LauncherPiaReader
        $reply=Invoke-LauncherPiaNative ('shell CLASSPATH='+$script:PiaReaderPath+':/system/framework/uiautomator.jar app_process /system/bin PiaUi public-ip')
        $match=[regex]::Match($reply,'(?m)^PIA_PUBLIC_IP:([^\r\n]+)\s*$')
        if(-not $match.Success){throw [IO.IOException]::new('The emulator did not return its VPN public IP.')}
        return (ConvertTo-LauncherPiaPublicIp $match.Groups[1].Value.Trim())
    }catch [OperationCanceledException]{throw}
    catch{
        $failure=[TimeoutException]::new('VPN public-IP check unavailable. The connection is not marked ready. '+$_.Exception.GetBaseException().Message)
        $failure.Data['PiaPublicIpUnavailable']=$true;throw $failure
    }
}
function Test-LauncherPiaSavedVpnConnected {
    param([datetime]$Deadline=[datetime]::MaxValue,[switch]$IncludeConnecting)
    if($Deadline -eq [datetime]::MaxValue){$Deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout)}
    try{$reply=Invoke-LauncherPiaNative 'shell dumpsys -t 5 connectivity; echo LAUNCHER_VPN_CHECK_DONE:$?' $deadline -AllowUnacknowledged}
    catch [TimeoutException]{ $failure=[TimeoutException]::new('Android VPN connection status is unavailable.',$_.Exception);$failure.Data['PiaStartupVpnStatusUnavailable']=$true;throw $failure }
    $text=[regex]::Replace([string]$reply,'(?m)^LAUNCHER_VPN_CHECK_DONE:[0-9]+\s*$','').Trim()
    if($reply -notmatch '(?m)^LAUNCHER_VPN_CHECK_DONE:0\s*$' -or -not $text -or $text -match 'DUMP TIMEOUT|Permission Denial|SecurityException'){
        $failure=[TimeoutException]::new('Android VPN connection status is unavailable.');$failure.Data['PiaStartupVpnStatusUnavailable']=$true;throw $failure
    }
    foreach($agent in [regex]::Matches($text,'(?m)^\s*NetworkAgentInfo[^\r\n]*')){
        if(($agent.Value -match '\btype:\s*VPN\[' -and $agent.Value -match '\bstate:\s*CONNECTED/CONNECTED\b') -or $agent.Value -match '\bni\{VPN\s+CONNECTED\b'){return $true}
        if($IncludeConnecting -and $agent.Value -match '(?:\btype:\s*VPN\[|\bni\{VPN\s)' -and $agent.Value -notmatch '\bDISCONNECTED\b'){return $true}
    }
    if($text -notmatch '(?m)^\s*(?:Current Networks:|NetworkAgentInfo|NetworkFactories|Active default network:|Network Requests:|NetworkRequestInfo)'){
        $failure=[TimeoutException]::new('Android returned incomplete VPN connection information.');$failure.Data['PiaStartupVpnStatusUnavailable']=$true;throw $failure
    }
    return $false
}
function ConvertTo-LauncherPiaPublicIp {
    param([string]$Value)
    $address=$null
    if($Value -notmatch '^\d{1,3}(?:\.\d{1,3}){3}$' -or -not [Net.IPAddress]::TryParse($Value,[ref]$address) -or $address.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork){throw [IO.IOException]::new('PIA did not return a valid public IPv4 address.')}
    $bytes=$address.GetAddressBytes()
    if($bytes[0] -in @(0,10,127) -or $bytes[0] -ge 224 -or ($bytes[0] -eq 172 -and $bytes[1] -ge 16 -and $bytes[1] -le 31) -or ($bytes[0] -eq 192 -and $bytes[1] -eq 168) -or ($bytes[0] -eq 169 -and $bytes[1] -eq 254) -or ($bytes[0] -eq 100 -and $bytes[1] -ge 64 -and $bytes[1] -le 127)){throw [IO.IOException]::new('PIA returned a local address instead of a public VPN IP.')}
    return $address.ToString()
}

function Start-LauncherUiAccountForm {
    if($Ui.RenewTask){throw 'Wait for emulator renewal to finish or cancel it first.'}

    if($Ui.AccountFormTask){Stop-LauncherUiAccountForm;return}
    if(Test-LauncherRunning $Ui.Directory){throw 'Stop the tool before filling account forms. Keep the emulators and app entry screens open.'}
    $resetActive=$Ui.Operation -eq 'Reset' -and (($Ui.Process -and -not $Ui.Process.HasExited) -or (Test-LauncherRunning $Ui.Directory))
    if($Ui.ForceClosePending -or $Ui.ForceCloseTask -or $Ui.ExportTask -or $Ui.ImportTask -or $resetActive){throw 'Wait for the current emulator operation to finish.'}
    $settings=Get-LauncherRuntimeSettings $Ui.ConfigPath
    $values=Read-LauncherUiConfig $Ui.ConfigPath;$settings.ExcludedLdPlayerIds=$values.ExcludedLdPlayerIds
    if($Ui.Settings){$null=$Ui.Settings.EndEdit();foreach($row in $Ui.Settings.Rows){if($row.Tag -eq 'ExcludedLdPlayerIds'){$settings.ExcludedLdPlayerIds=[string]$row.Cells[1].Value}}}
    $directory=Join-Path $Ui.Directory 'restore';$null=[IO.Directory]::CreateDirectory($directory)
    $token=[guid]::NewGuid().ToString('N');$stop=Join-Path $directory ('account-form-'+$token+'.stop');$settings.StopFilePath=$stop
    $settings.AccountFormDirectory=Join-Path $directory ('account-form/'+$token)
    $definitions=foreach($name in (Get-LauncherAccountFormFunctionNames)){'function '+$name+" {`n"+(Get-Command $name -CommandType Function).Definition+"`n}"}
    $worker=[Management.Automation.PowerShell]::Create()
    try{
        $null=$worker.AddScript('param($Definitions,$Settings) $ErrorActionPreference="Stop";. ([scriptblock]::Create($Definitions));Invoke-LauncherFillAccountForms $Settings').AddArgument(($definitions -join "`n")).AddArgument($settings)
        $handle=$worker.BeginInvoke();$Ui.AccountFormTask=@{Worker=$worker;Handle=$handle;StopPath=$stop;InfoRead=0}
        foreach($name in @('Renew','Start','Stop','Save','Reload','Reset','ResetCount','SkipRepair','ExportData','ImportData','Arrange','InstancesPerRow','ServerGroup','PiaGroup','PiaRefresh','PiaCaptureCurrent','LaunchMode','ForceClose','StopClose','CloseEmulators')){
            Set-LauncherUiProperty $Ui[$name] Enabled $false
        }
        Set-LauncherUiProperty $Ui.Status Text 'Filling Create Account forms...'
        Set-LauncherUiProperty $Ui.AccountForm Text 'Cancel form fill'
        Add-LauncherUiLog "Running the original Create Account form script on non-excluded emulators, using its own ADB timing. No accounts will be submitted.`r`n"
    }catch{$worker.Dispose();throw}
}
function New-LauncherAccountFormJob {param([IntPtr]$Handle);$gate=[string]::Intern('Launcher.AccountForm.Job');[Threading.Monitor]::Enter($gate);try{if(-not ('LauncherAccountFormJob' -as [type])){Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
public sealed class LauncherAccountFormJob:IDisposable {
 IntPtr handle;
 [StructLayout(LayoutKind.Sequential)]struct Basic {public long PerProcess,PerJob;public uint Flags;public UIntPtr Minimum,Maximum;public uint Active;public UIntPtr Affinity;public uint Priority,Scheduling;}
 [StructLayout(LayoutKind.Sequential)]struct Counters {public ulong ReadOps,WriteOps,OtherOps,ReadBytes,WriteBytes,OtherBytes;}
 [StructLayout(LayoutKind.Sequential)]struct Extended {public Basic Basic;public Counters Io;public UIntPtr ProcessMemory,JobMemory,PeakProcess,PeakJob;}
 [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]static extern IntPtr CreateJobObject(IntPtr attributes,string name);
 [DllImport("kernel32.dll",SetLastError=true)]static extern bool SetInformationJobObject(IntPtr job,int kind,ref Extended data,uint length);
 [DllImport("kernel32.dll",SetLastError=true)]static extern bool AssignProcessToJobObject(IntPtr job,IntPtr process);
 [DllImport("kernel32.dll")]static extern bool CloseHandle(IntPtr handle);
 public LauncherAccountFormJob(IntPtr process){handle=CreateJobObject(IntPtr.Zero,null);if(handle==IntPtr.Zero)throw new Win32Exception();try{var value=new Extended();value.Basic.Flags=0x2000;if(!SetInformationJobObject(handle,9,ref value,(uint)Marshal.SizeOf(typeof(Extended)))||!AssignProcessToJobObject(handle,process))throw new Win32Exception();}catch{Dispose();throw;}}
 public void Dispose(){if(handle!=IntPtr.Zero){CloseHandle(handle);handle=IntPtr.Zero;}}
}

'@}}finally{[Threading.Monitor]::Exit($gate)};if($Handle -eq [IntPtr]::Zero){return};return [LauncherAccountFormJob]::new($Handle)}
function Stop-LauncherUiAccountForm {
    if($Ui.AccountFormTask){[IO.File]::WriteAllText($Ui.AccountFormTask.StopPath,'stop');Set-LauncherUiProperty $Ui.AccountForm Text 'Cancelling form fill...'}
}
function Invoke-LauncherAccountFormOne {
    param($Settings,[int]$Id,[string]$Directory,[string]$Payload,[string]$Adb,$Gate)
    $Config=$Settings;$InstanceIndex=$Id
    try{
        while(-not $Gate.Wait(50)){if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Account form filling cancelled.')}}
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Account form filling cancelled.')}
        [IO.Directory]::CreateDirectory($Directory)|Out-Null
        $mapped=Invoke-LauncherAccountFormProcess $Settings.LdConsolePath @('adb','--index',"$Id",'--command','get-serialno') ([int]$Settings.CommandTimeout)
        $serial=([string]$mapped.Output).Trim()
        if($mapped.ExitCode -ne 0 -or $serial -cnotmatch '^(?:emulator-[0-9]+|(?:127\.0\.0\.1|localhost):[0-9]+)$'){throw 'Could not resolve this emulator to an online ADB serial.'}
        $ps=Join-Path $env:WINDIR 'System32/WindowsPowerShell/v1.0/powershell.exe'
        $result=Invoke-LauncherAccountFormProcess $ps @('-NoLogo','-NoProfile','-ExecutionPolicy','Bypass','-File',$Payload,'-WorkerSerial',$serial,'-WorkerRoot',$Directory,'-WorkerAdb',$Adb,'-WorkerMode','run','-ControllerPid',"$PID") 1260 (Join-Path $Directory 'console.txt')
        $path=Join-Path $Directory 'status.json'
        if(-not [IO.File]::Exists($path)){throw 'The original account-form worker returned no status. See its diagnostic folder.'}
        $status=ConvertFrom-Json ([IO.File]::ReadAllText($path))
        if($status.Serial -cne $serial -or $status.ExitCode -ne $result.ExitCode){throw 'The original account-form worker result did not match its emulator.'}
        if($result.ExitCode -ne 0){Write-Host ('[LDPlayer '+$Id+'] Form filling stopped: '+$status.Error)}
        return @{Id=$Id;Completed=[int]$status.Completed;Skipped=[int]$status.Skipped;Failed=($result.ExitCode -ne 0);Cancelled=$false}
    }catch [OperationCanceledException]{return @{Id=$Id;Completed=0;Skipped=0;Failed=$false;Cancelled=$true}}
    catch{Write-Host ('[LDPlayer '+$Id+'] Form filling stopped: '+$_.Exception.GetBaseException().Message);return @{Id=$Id;Completed=0;Skipped=0;Failed=$true;Cancelled=$false}}
}
function Invoke-LauncherAccountFormProcess {
    param([string]$File,[string[]]$Arguments,[int]$TimeoutSeconds=30,[string]$LogPath='')
    $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=$File;$info.Arguments=($Arguments|ForEach-Object{ConvertTo-NativeArgument $_}) -join ' '
    $info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
    $process=[Diagnostics.Process]::new();$process.StartInfo=$info;$job=$null
    try{
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Account form filling cancelled.')}
        $null=New-LauncherAccountFormJob ([IntPtr]::Zero)
        if(-not $process.Start()){throw 'The account-form command did not start.'}
        $job=New-LauncherAccountFormJob $process.Handle
        $stdout=$process.StandardOutput.ReadToEndAsync();$stderr=$process.StandardError.ReadToEndAsync();$timer=[Diagnostics.Stopwatch]::StartNew()
        while(-not $process.WaitForExit(50)){
            if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Account form filling cancelled.')}
            if($timer.Elapsed.TotalSeconds -ge $TimeoutSeconds){throw 'The account-form command timed out.'}
        }
        $output=$stdout.GetAwaiter().GetResult();$errors=$stderr.GetAwaiter().GetResult()
        if($LogPath){[IO.File]::WriteAllText($LogPath,$output,[Text.UTF8Encoding]::new($false));[IO.File]::WriteAllText(($LogPath+'.stderr'),$errors,[Text.UTF8Encoding]::new($false))}
        return @{ExitCode=$process.ExitCode;Output=$output;Error=$errors}
    }finally{if($job){$job.Dispose()}else{try{if(-not $process.HasExited){$process.Kill()}}catch{}};$process.Dispose()}
}
function Complete-LauncherUiAccountForm {
    $task=$Ui.AccountFormTask
    if(-not $task){return}
    while($task.InfoRead -lt $task.Worker.Streams.Information.Count){Add-LauncherUiLog ([string]$task.Worker.Streams.Information[$task.InfoRead].MessageData+"`r`n");$task.InfoRead++}
    if(-not $task.Handle.IsCompleted){return}
    try{
        $output=@($task.Worker.EndInvoke($task.Handle))
        if($task.Worker.Streams.Error.Count){throw $task.Worker.Streams.Error[0].Exception}
        $result=$output[-1]
        $message=if($result.Cancelled){'Account form filling cancelled.'}elseif(-not $result.Total){'No running, non-excluded emulators.'}else{'Account forms filled: '+$result.Completed+'. Skipped: '+$result.Skipped+'. No accounts submitted.'}
        if(@($result.Failed).Count){$message+=' Failed emulator IDs: '+($result.Failed -join ', ')+'. Diagnostics: '+$result.Directory}
        Add-LauncherUiLog ($message+"`r`n")
    }catch{Add-LauncherUiLog ('Account form: '+$_.Exception.GetBaseException().Message+"`r`n")}
    finally{$task.Worker.Dispose();if([IO.File]::Exists($task.StopPath)){[IO.File]::Delete($task.StopPath)};$Ui.AccountFormTask=$null;Set-LauncherUiProperty $Ui.AccountForm Text 'Fill Create Account Form'}
}
function Get-LauncherAccountFormFunctionNames {return @('ConvertTo-NativeArgument','Get-LauncherAccountFormFunctionNames','Get-LauncherAccountFormOriginal','Invoke-LauncherAccountFormOne','Invoke-LauncherAccountFormProcess','Invoke-LauncherFillAccountForms','New-LauncherAccountFormJob','Protect-DiskBackupDirectory','Test-FlowStopRequested','Write-LauncherOriginalAccountForm')}
function Invoke-LauncherFillAccountForms {
    param($Settings)
    $Config=$Settings;$InstanceIndex=-1;$excluded=[Collections.Generic.HashSet[int]]::new()
    foreach($entry in @($Settings.ExcludedLdPlayerIds)){foreach($part in ([string]$entry -split ',')){
        if(-not $part.Trim()){continue};$id=0;if(-not [int]::TryParse($part.Trim(),[ref]$id) -or $id -lt 0){throw 'Check ExcludedLdPlayerIds before filling account forms.'};$null=$excluded.Add($id)
    }}
    $listing=Invoke-LauncherAccountFormProcess $Settings.LdConsolePath @('list2') ([int]$Settings.CommandTimeout)
    if($listing.ExitCode -ne 0){throw 'Could not list the running emulators.'}
    $ids=[Collections.Generic.HashSet[int]]::new();$valid=0
    foreach($line in ([string]$listing.Output -split '\r?\n')){
        $fields=$line.Split(',');$id=0;$uiPid=0;$vmPid=0
        if($fields.Count -lt 7 -or -not [int]::TryParse($fields[0],[ref]$id) -or $id -lt 0 -or -not [int]::TryParse($fields[5],[ref]$uiPid) -or -not [int]::TryParse($fields[6],[ref]$vmPid)){continue}
        $valid++;if(-not $excluded.Contains($id) -and ($uiPid -gt 0 -or $vmPid -gt 0 -or $fields[4] -eq '1')){$null=$ids.Add($id)}
    }
    if(-not $valid){throw 'LDPlayer returned no usable emulator records.'}
    if(-not $ids.Count){return @{Completed=0;Skipped=0;Failed=@();Cancelled=$false;Total=0}}
    if(Test-FlowStopRequested){return @{Completed=0;Skipped=0;Failed=@();Cancelled=$true;Total=$ids.Count}}
    $adb=Join-Path ([IO.Path]::GetDirectoryName($Settings.LdConsolePath)) 'adb.exe'
    if(-not [IO.File]::Exists($adb)){throw 'LDPlayer adb.exe is missing.'}
    $files=Write-LauncherOriginalAccountForm $Settings.AccountFormDirectory
    $state=[Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    foreach($name in (Get-LauncherAccountFormFunctionNames)){$state.Commands.Add([Management.Automation.Runspaces.SessionStateFunctionEntry]::new($name,(Get-Command $name -CommandType Function).Definition))}
    $pool=[Management.Automation.Runspaces.RunspaceFactory]::CreateRunspacePool(1,$ids.Count,$state,$Host);$gate=[Threading.ManualResetEventSlim]::new($false)
    $tasks=[Collections.Generic.List[object]]::new();$failed=[Collections.Generic.List[int]]::new();$completed=0;$skipped=0;$cancelled=$false
    try{
        $pool.Open()
        foreach($id in @($ids|Sort-Object)){
            if(Test-FlowStopRequested){$cancelled=$true;break}
            $worker=[Management.Automation.PowerShell]::Create();$worker.RunspacePool=$pool
            try{
                $directory=Join-Path $Settings.AccountFormDirectory ([string]$id)
                $null=$worker.AddScript('param($Settings,$Id,$Directory,$Payload,$Adb,$Gate) $ErrorActionPreference="Stop";Invoke-LauncherAccountFormOne $Settings $Id $Directory $Payload $Adb $Gate').AddArgument($Settings).AddArgument($id).AddArgument($directory).AddArgument($files.Worker).AddArgument($adb).AddArgument($gate)
                $tasks.Add(@{Worker=$worker;Handle=$worker.BeginInvoke();Id=$id;Done=$false;InfoRead=0})
            }catch{$worker.Dispose();$failed.Add($id)}
        }
        $gate.Set()
        while(@($tasks|Where-Object{-not $_.Done}).Count){
            if(Test-FlowStopRequested){$cancelled=$true}
            foreach($task in $tasks){
                while($task.InfoRead -lt $task.Worker.Streams.Information.Count){Write-Host ([string]$task.Worker.Streams.Information[$task.InfoRead].MessageData);$task.InfoRead++}
                if($task.Done -or -not $task.Handle.IsCompleted){continue}
                try{
                    $output=@($task.Worker.EndInvoke($task.Handle));$result=$output[-1];if(-not $result){throw 'Form worker returned no result.'}
                    $completed+=[int]$result.Completed;$skipped+=[int]$result.Skipped
                    if($result.Cancelled){$cancelled=$true}elseif($result.Failed){$failed.Add($task.Id)}
                    Write-Host ('[LDPlayer '+$task.Id+'] Forms filled: '+$result.Completed+'. Skipped: '+$result.Skipped+'.')
                }catch{$failed.Add($task.Id)}finally{$task.Done=$true}
            }
            if(@($tasks|Where-Object{-not $_.Done}).Count){Start-Sleep -Milliseconds 100}
        }
    }finally{
        $gate.Set();foreach($task in $tasks){if(-not $task.Done){$task.Worker.Stop()};$task.Worker.Dispose()};$pool.Close();$pool.Dispose();$gate.Dispose()
    }
    return @{Completed=$completed;Skipped=$skipped;Failed=@($failed|Sort-Object);Cancelled=$cancelled;Total=$ids.Count;Directory=$Settings.AccountFormDirectory}
}
function Get-LauncherAccountFormOriginal {
    $source=[IO.MemoryStream]::new([Convert]::FromBase64String('H4sIAAAAAAAEAN2921YbWbYg+l5j1D/EyNTeIVlSgPClMq2tzMSAEyqxTQMuwwbSHUgBRFpSqCJCBhWmH/pT+vl8xek/6S/peVn3WCHAmdl9xmHvSoci1nWuueaa9/VTMrzKguzi4q9/KZJynA3jMT0F32xu7R6uf3y1uX788WBr9/Xg3/7bxeo31W9v3m1uwbcefJpl10leXCXjcZTcJEH3bbabXWb4716eXaRjeLV1kwznZZpN97JxOlwErxazuCiC7kY2mcTTUfBNo0xuysHJzrvoNVQ4e/lyP4lH6+PxIbxuNpLp55fOuFr9oDGL87IYUNWgW8zGaRmEzR8nrV+/DfbefdjaP9je2t39uLd+vPtuffM0/7ERdtb6QXrR5JrRRjafQs1pEqy1bj/kaZl0t/I8y4NwZ/o5HqejoBjm6awMZvFinMWjsB8kN9BJ764f/HvQPDmgr68Aep9gxBt5EpeJaPukd9ZqAWyo/Mp58G8JNjxOPifjf/vrX3zjAzjGeTxpnhRlnk4vzxofsvxTkh8keRqPB2HYCZwv+1lW+t6vj859r99ko2QQ5vMpfkqn5VljI5uWeTYeJ/leOhqstv76F/y/BoFgfUirlScXSZ5Mh0kwCMKDMpuFf/3LQVJ2D6DpYYlNBt1/wOJD2WAN6jK8Xsajc6jQmM7HY/2yoJlU38/i4af4knogPIxGybgE6JdJFIe62BRWeeMqGX6CgiebAOnDdIKI8iad/iMezxNdcgSoM06niVPwfTl8m11H66MRVJmXSdHs4ZxlLYDMZppDnfQiaBogbgW3xq+7IBkXSXD79yyddvfi8iog5DzcerMXNMNNHPmrNC+vRvHiNAzaQfNngBYOIui+zvJJDBi6gL83b0aj7vb2ZFIUYQuKhV0s3Njb2WzdwZAQQDCSt8l1d6dMJgH993AxSwIYYjIss3xB7cG6iEFYk9CTGmeX0I4xWHuyiA4RlDHADP8kybS4ysqlFblYNJuadSeAUFcF1PupGf49ns7jfBF2wtfJeS4e38T58Ar+XZ/l6Zh+49u/z6cJ/TPGX+vzy3lRwsNBMoNZnyc5PL+DOfPT2+yzfLmZDPnRWMXrqyQZM5AAJ2kst3cGriXTEeyJD1iqiolzQNFpPEkIrwEdw+qnXcBQbLlaOYHNtNjTuGxU/pwW6fk42cISH9LpKLuuqc4fN+eTmdMCff0HNpPCxljsZgUuT+MiBmQ0tt1sthuf08zMymKD8cKczIohwDebZOe/AZDOfroVYx54dl+fmhswXge78DJYD/uvs/EoyQchlezG4V3nEY2e+xp95TZ6Ht61LOCP3osF4Fm0TLJSIPnhvVu3DyYJEixGhw9xWr4pBqvRah9IpXh6N8zF0wFvgMEqjHORzUtcDfh1Z/ZYluPkDbb24vmqSXc+p8NkPynm47IyzPO4HF69juFwG3lW7gI+zPPkDcxFo8/FfEpYHOzDEZlNuhIEwe1f/xLAXyMez64AlnAKxOfDUXJxeZX+9mk8mWazf+ZFOf98fbP41/qrjc2t1z9v7/z9l903b9/t/Zf9g8P3//hwdPyfq721p8+ev/jbd9+H0WG2cRXn63keL3DQ2PoFnIPNRlzCHpyVg15fPgZdONB7q6vqRbvdkiOiUeEQB93fgHQABHpR1Hv+BUjVVjy86r4j9ACCKkd+QvSR5xd0gS6nk/kkWIXH+IYeVcloN5lellets7uW7otINYGkO5wggIPwZL37n3H3X2dh0EXGQnyVH1e736svXuTqTrNyCGQsToF4UGVrcjRBb8X2gIvbZfOknOdT98sdP4p/yqscCEIIzMh4FED3wWUyTXI8MuJgmlwHvefdISxOPCyTPCBwTOcTOEuHgSRKESDLXRVf5EGk8GWRxPnAB/C11VUD5vDrhahBFN1bpafL957K0vHNZrwYnAC0r/hkbq593zHPYPhc7EzfYKtNGk6Hu2iJRW3AcO/rrin6afdEJQFkPC0FgskeA7OPDjZuAwr4VM1vic2n1rsxA+4nvQFeqk94ZrExyBXI7ydh2/7YDs+C8M6qJUmzrte2KsrvomrQEAxMeHK7encW3PbubtfuAHMvfBzF9vbLyeQlshId0XhHzoanwrztNp4a1DC/BU6oizxggkww0uE8HluHPXIPXWKuZDUTeOsFzLbsai5yfZx+VsSJJm9xmEH3ssStzdsSOZxu8k+eDsgJwwTlgR345FQy2NHgAMjntBwvsAjwcEkLwCm2z+FVEgxVzeA6LoLhOIMtGgWHV2kRJJP5OAbGKbgmXi6AV3BgzWaw9FF4Z88MT4gu85piNv65SrRHYq9WWvOpXQ/72QJSCyfhm3Q8TosEBjwqDHhBSwQkmBZKN7C/B8Sqyx21kcDxP73EgiD/HJQgaXQPxkkyw42iWxR1+4Fz/EV89LUH/F0SIOy6OlIaictS48AkwKHwKIADMogvkDIBGgUTZqyj4G0WxMMhiVe4EsX8fJLCaTGKwsCBNRzBcguenJ011vNLIG7TskD55ToFqn3W+HmcncdjISq2HrQk10jvByebaXw5BazHuaP0Qq9hhgQ5oBfyrAPmSh+q+WVxmO3Pp/IElyDCoyGoDMas0CbOt1uEHZdY3FUax/NCTVZ8rZW8JL6HomCezMYLGt+/qyVCmesn3f7aD//eMwbf2F0/ONw62jncALmdRN5VvZbNcH3zVXBBzMnLAAjOSyQ4TG30IAM+08MAyExTDEG/UnMU1Ngu8c1/nX4jRnMXXKTTeAyfbl30JHYMsJOWKdoaxzPcv5UN42DQYTxrnoyyOXDYZ42jjno81pRcyFPQftDV84G1Iq0FiBLpdDZHmaOMZ2FHngjW1tsHZB41G0etpZ+P1UF2j9RqCqN6Zk2XxWzZUz24TmeJf7I943ntK2ZeYNO/b+695d/vq77W6oTfra6GfyoE16+RtoOctX/YbLybIZ8FrzsnKFyfNZh3x2cNwTIuPhmSRVwcwovoTfwp+Rn5tHT4JimvMpiAUTnamX7OPiVNAn/nJ6OnVoWgYPtEmJu958CGtQwSy+JgEbzb2A9KSW6ZhJrMJbXAvTt8IFDtLkg2msfB473T2Miz2YDHppDmAMS0ZBvWZbCq5/5IMtoosnk+TLhp5GGAHOlfl3k8u4Im1AsYVBJP1M/ztJzEYlwVsmw0T3iQx9d4cu9MgMeBkbzOswkqDps0Q0NCaKQFzlbK20T5aP6uECH5EfpIdF3UM9lK0es+/IinlyAHrXZWO2JY0Yd0hMAVv7aT9PKqlEvFvG1SpHkyIkgPXoCoyV3zCJExtAp8F63eOYNUa6S4BLuKLmB2W+BLBJrBllv1OmvPVkHyXVEF4psmzV5OiZ55Qi0TtrS+fhC9osUEvgJ3utnaEx5PC84Q8xu3rj4anUi0MZf9Z/FOrDxhQZOH46saYT1RiJen07x/Wak5CQL+IWDAEOlUhvN+mpYwpL30Bhh9YxzZMCe+eplCDcoIbZoN3ugg/gzDFk10LMxXO4AFAex6eml2TMr3gUn0YEUEVcGdnMfYAf8r9O7AjuMTghU7XC8W06HqHojT8vpm57y93e5pTBHQwyk3XWkO21kfojiAajhhCajpGDsooh0WFrkSv7QGMoKjYZTktYCQy6dgysi7ydWUZl+AgqdlDeieBsyxMJGrAEUMMQLoH2QX5XWcJ9wGd7q8N7uG1V1Op0KlO4F7iHOA9NnlNP2XnB4P0OrwTTJK4wjOEfwfnzNWJyBRjYS+Swiuhck7499FBkAbXkHXJNcCRyiGFu1i8aqOBYt90O3aX3Vr2DW1huUjqlBpiwGBJwCWjl4huwFgw93uKZiivh1ITUWjiZaoATeBj/3gaNDIo6MVJlltJmNH/eAYXx/br4/7wQd8TcREfOoH2/iKSYp6t3E0aGKzbVV6rVXpYuOYCh23dX231PGdZ268UCh54Cz7JpTlS7uW0wgdQqqONJ+Jo8jT3zi5KAdGjS9vkriY54kkvEdKv9OKxIOnFWA4ljVy/KBGcoSS1UxFJ/kRof4x+nDn9iA1T9A+P3jaP89KQJb7OjjGDra/qgPeVu1azDQX5pAMoko0I1TFtSDkBHAyNiJEuuI9oCLPoMvfCQ3xU5vLtVbWBNrB57YoCy/vavHFeBR8anXgNFreU0U/IEow4InCCBH5BxZvBcMkZB/YPJbUpmq50kd3gNww90hqaUHmOoKadxSrIE56ycYRN24wiMg9ypaISZQ/os20mGVF0gQ5OLC5L0vEJTvD/SKuUhCb7PybBEaG/PwhyBZTEHXenRdJ/jkZdRogBaVYhhSTghnH7VwMftLFtGJfwGQI52Y6QlUiklBPG9TOcJzE08FbZDHGcE4EuhohmjlX1PxDh9Tzlw9XiUZxhzw0jeY+UjMt5r6pM9IR2hUkb7p+DvP+GG0cd41hbICo34VjzmJgYaN1jDLbrSfRiwc0fGQ1fPSQhg2kd20TCBFJJ2F6xLITdIjgqkZsg4CU66igjQKoLF2fzfhkxhNMi3Zop1ICNgmjIDBuZJNZNgWZfxCGGjMuMtiIg5M8uUxuaFaAi01ugP0nTosnk415nkPF11SWOzy9bf74H+noh9ODduu0aM9PR234B94NZTc/nPx6d1qcwee70NQ+UY/RwZxYNAu9tCDMZX7Os/msOAlVk+FZRCroiKTN4kOKpgPbstkOV1ABdausLbBXzT04Q0tVPh3g5AqanbDCfgszCOTcwraCyBYcpbOk6QwpHcmxtNrhaQFTPXtyevcSmgMQnGejxQ/Rkx9bzR8HdT18Of1XK5TUCv0ICDZk7pUWKhvsOBFprnJX9AHweDQIYGH1unrg4Y4B4fC7AOBds8Y1M55ASmwcTQqBpXI6pjZF1jK8enp+nBAlB7LGyeqZq5ThLwbC+pq5yJHeudtIVJVIg2CRaNMJT88nr6nW6Umz+yOABsRg/vf0zPMqrGiLqM97xnXDRgNRVgykJ8bQbyx8n9fEZwkhX5mnoky3cdNvXPlKPFMlFubCkMl4NehmedC44h/+oXsseRXZvHHTaSw6jetO46pKG9l4LzFf23EcxKpXh47Q2r8o4InLqofC1Us6DhsKm0SpodKxGZDQTEStZ4i9bcV3Mon+g5/JbUJsLtln4BCAWuWWaI+XQvyIdkZBd7h0UFCk1gzucU0BJjOf+y3hdUwgyo7MAOITM3+rfcHvrfr5SobxcmSRczzqqMdj/SiUO/Ind2fTJ+6kcu4q0N9VlpfYGNboGWONAUk/A3wehHuysH5ME4WA1FzOlBi5LVlYukCircVhvhof9QEjaPi6qPUFGHrnVeiyMUR6mrJP2VSzcjzYSNjiY0iZaKunFBphsenyKiGu9DJH2TyIZ7MoeIV8TADTKTP+nmdA1fEkzBP0WgtbFiYoPschx8aoDevVA0Yu/EhWu99/jBpn7bDlsnZDfRAranwfshgDZUJpM373IZGjDzd3oZQvDJ+ldtspii0vQb95Gs9hY6KRXCAj/LNSjIZxPlpht6wxtd4V5YDoRjeTcehoZxpcanAC386a9f0N4/KhHbg9gPB8EQ+JWIjeooNkDJB+m42ASQhXVqbwELYq2wAVbOslgOp8XibNUEpvXWDtWmqLvExHK6KHz2ly3ZAcmFtbYEsoRBcbh+6cMbM4IMZtiAQ9v+rkvMJXyLrArTjjOMddg84f4a/AQzAHoVgK82fDXSo1sPMKEi8lq6y6h1oOcyGV+vrLWu0XxU08uK1nNTVUH0u0EcGQ1vZ2N7uUdjUiJldpkqNT6iJgKAbzafw5TsfxOWrj5gUSoQvYN112eEVTHLmLGO3ft6+45hAty2G3uqfOhZeWifRoCGgtb302p8Yf1pb2R1DevQ43I+mH8H6UtMPhWqrHWormh8ESe1xdx3X0jHSGpry92qFuo6NWn1SBvm/HLoFgdZ9l8aKRyhOfau2TZqsvdXee0swQiOKvWOnl2dbUG/vL4PAFueBm+XXJBr4HMCzYQAfLd5qmig5dLgwNXctmT1yJ1/Sx4Jko9ZSDu7wuA2kpDqrrxasuimefkxwILtJd4QHOuk6bznq0O6a0CrL99CLNJ3CEm/KbaNtUl1jOYoCA5CzG1hhkFuXwbVlX67fY8kkKvxedZ60qCwsjy+P7Jy9sqNWTVwEAAOJo5+zvoithofA3JNnfuobou2yIzSYVtlj8o5eHyvlU0bgqd60vGMzh9QFs1psqx3FRdtF2VN6UkkxJYY67ddwQ5tMuSS3AFDUbB7NkqFVR9qE5oK+RcB7vu86R4jM92/V5aIPqmA3vcK7MfuYmbf36KAtzBBpnPKPwRk2YtaV/3eABAStmPeUcM/CHxJhlndCIwU+3dwrCZlyEKbX6IiPQIbYuLEI4c/hiIgZh6D1yBr/DI5+a+3pfP3M0VaHXNxdXzhVu/NZpoI9LRuYD3nXRHlCSJEdJ7kRwIOFZSzvB+QZADfAPg7ojD9MMd6bFDJcSGJR4DBRvtOhK6T5sW/vIK81BP0kuaOk6u2pWCSRxSwe/7OztbW2+RLksyPKA6wSiUkBwCYATLWGrC4FOCtTB26y8whGiEyjMfoouTHkwvILDDp1BH6giqGz+PixqOS8G4cGndDZLRmGNgoD2N5Kf/eQyLUp2wQqajn98S72R7vwGxL5iUKgeHSelHpbXNHUf4pkGdjIWIVKblnBGA9jyAGD02nz5tndXgLhcxuN+gOb+Irjt0ct+gP6dt2viB7qT3T4VP26fIW88g0mi1e32OYwVRnoOmGPwxqSZiMgh1Ge5OmCjVafpbG3hb7zSQ7+26lfa63UfafuLjzVMauW9QR5a6jy8w6BGdRYpzkQbTtj6dKsdV/EFTGwXw1oxEDRP42nZBCkPPVpBBAvCk19ZNXAGHHhInq/aGxUqd4HbAn5uaHSyrk0zr6wIg89pBjhj8IQhCDcnZyGM45WIeVGBDhyS8xsQwsZvpEZVReAFheGoFk8av50NGr/dmRVTjOJJueK6qpi68TtDtkA8cExmFRBNB43U4sRovL3a8Tqc0BCJak/4xa2fNNJu74yF61cwIfhBTDQWWr1zq4oh4LxNTt7i6k3otHsdoxK0DVPqmCXwFXVWZbPsxZPNeI14ukE59zPHqouxKd23c4xkrCClwBOMcN4gy+ggMHhrbX6VC7zaD2iFy6C3ho8EZAanbsPUVnDIJkD6zIvxqCa+t+LB/JyHDfLY05anHWN3wZB62kJuD0zABySmJHhu4+SEzT/AHf/U1HPVUxUzrVJpgu4Ae+3LTTloWnvUnOCDoNK6Q745y0slxYmWXA2hGDQqbFRnuAvWhFgjv/fM7ygteioa9hLjK83OazxerdpGfh4vZldFs0Eyeod1KLsobfLjIXo00hPLyPwsPB4VJvrEc2wEPb880jk0KjlWj0i+Y4rku+RtQj+wMZ9QvmMJ5YfoiSLGJ/uYT9mAgN6HwPYNuj1zf9wIN5jGDVMjGhL8cilgOv3kZ+1uCN+ES0xwy60u2KemseCPPHD4KQjyQAwbloAcQ5tkwGoJIjeL9mnNey+ksDuLfq68eSXfkP8Ajg4NLP1z4MQ+3d25bsJQQIY4IhBoWFSTYdK4cSqwZbFS6zLx+HU1gNs4ls5CfQr5Y58iuxhD5hIATo314ZGhc4OPBBlRRELv0gHfZT38LgGAl78HgjQHC7PwDTfKM7IcPvANfbRATdA4By5LCTb25KcLpFDThSJR04Ux7+kNfWWofIdPddO1YiVosDfdXofh2pbvX4+zLG9is+3oeesJluESrZXvWq1OtQ2eE0672sZCtIFlulym11rprbVavwPmCKn2IOyFSnMl3qyGVbDiPvb7un0YqKmR15o5xn7wCpeDGnZbtMmBQS+d4xp79gRRbMYLST6PkzhHNY4OnYCPRiTOvmHD/TbAsMSCTBMg+mAwKmmdMSgXA/DQsIUuQoAy0zKCruRLKclhjbCQjX2aZtfTYJRepmVQXMWzBISqKUgVINmTZjooQBwqqAHooQ+TovMpnpynl3PgQQJxdESCXDrKW+E//BDtrStEYyD4GKRCpL76rBE9BDYOM54pOEZH3TVyN15W5thTRgVDqlIf2s8eUGobS7lntZqA4T7yTB+6JrvZuKTJLZlpk1Cii6jwJHrxqMk1qVIvesh0vRPhwclZIOlhLs5+D/tyrWZ2hF42UdMaVWqFvAW5PZ9XABSmQ9hHFA2u7VlV9Kig00CvCzJjfuOV5cEny0cfujzE6EOLyRCBwV92W5bdFmVhVEMRcunzox6lFxScCWJI9StP9Bwnek4T/f4FPNFM9QLhXoMpnZ+xokiNRL6m0B7ZS7vtEkgD0n4yuYmLONCoQiKt5tMbaaeHAcTYwkB3tPL9i8gVrCqEVK6veLI4YWrwC5nlNHMMI/EpoKmUpzYbcpVr9Os0LzDjUrWk18BKY7JNCFkuR40sM1WlVY56NVugpjVGIpE6gprriea61fZh3aPV7+rbF9usPTCqEqj8suZnVOcKjyuu6Wx7KkA8mxyjeAOHyFPTD+6z4XaAf1peoD6XGo7MY/F1Oh1199LhpyR/Rbq/ZuMwLcdJp8HaGeMMPMgmaIVJS0z/NKMqBZxiBdpYgw22BQnPjinG6aDminJ6XacgDZZZJhsapxjTyWH+MWAFbjU0yAakfuaT8zodJcFlHiuVJJ2Q58kYDb6yIZUZo8Qh97nH6ywosDIcyLMxbKzJnLuAsQVFhtnAPqP6dgiTQAeUP/wMvekNxBFAgERX5KdPxPM2MKY3a+73tvHdlVR6zPYz+t+sEWqYNtAl7rJVXkkKOnb/x+1n5vgEA29aTqUU5OB+PBClDJmoR0IR0M3qpzX85JIhXJCBrd2Jo/2O8+LnDvznVYvJ+t+e89awypy7lc6x0rlRyUtnCB+WCVkLD0FhQctT1ytq0TyvRMTDQjC9Nf4bXIy1B2JFnkTfiU7kx7Hx0eBtagJKQrkz5WYJ+xtHA4V7fYoGYSkElmdlrQ/cOPfkP60qSEX0psqP32u6NtHWpkk7RXdrMisXZMbyh8n7+fQ/cBezgsSSt1gVovnBvtSFVKQyy0fhqC0rmIw26lg8rR+L1teeGw4NNe1LBcpxW9WxlR/77HzdqhKAJZqOiip3XuWPPGqY0lHDNIYeCkC0weT1aDZDd+sOcesO1dZ98ZzVxXMfCyV8+PhkT6wID6A3BJfe85bQtyBA2oOOtak9Wpd9w/1cRHtIZCVtUvXYVdVOur2zrvqxispoOru941rzpNJYflpTkh06eZvu+dwQ3hjI0h2YTgO/06ejQWcrq2ythltt/YL9Ie7viuAZSvem0PIb4X5MiafGL54KDkR5i588ruE6jV7E/NxgHhXCM6gwRKLDQMy17/pSyZqMpGoN9HuJsr7+l0Q3MN8zkDWs6AbxEc5u1oCW4iSvaWqYoJV40FTl2roBIPmiVHIzI/0GIOfA6KGrW195YQzBKG4GBliv8RwTKCICXJ/WDBE1JMXAwaiq3yeHRAoHz1+bve+/rK22Tke3a3eGeydChby11Gz5adsqQaRPT1I8btsSyoZ0SWtcxjMcn2OCK8XIeT2lKIyFB/yBjA/YvvwFBAJ+CwUclOOhGlB7Ev1NjJO+jp2vveip6OFObdEcjc1GIWOVcNhOhK+cCv1rzhb17dQUfjjx6Tp0aytrrTPlfCYUY8BKCFSTKLw4gN2PXdHsLcjCYmwmxZAdVkw6wJU80hp/QAlrm4EmXgBAtwEsPT4mGNWNwgBszwiV0ycMDMVrsVwOxvnCFal6Sxx5uFzPnt/dT3c0wZA9EpNpjEu+h17Uvs2z2ZGXTyilaPH8CQ6iZVQ49lbQPXWjZ5U6HzxMhtyIyMV0eSid3mql6nZ9Vd7yXPe4E31n1ZUDkn539lFSV8h68ZWL1TJIzmBpi/cQnOXLLpIuLu2gaVqNjVMSd+o9rWOGxccNHkbd62hCyVoIWUhrHOz3pHd4MH6jYZmmzWeBfolCuvNqwXvAYFkpTDMZLXXkXJ7wRaCpwDhGbf7HlKw5Uh3RSfToPW0eiU51kCBDFWPC9R+EAS7LWoGpQG1ff1+J0vVdkuPVLaPjgzr849FwafTNV6Oj1pbHYwxSjcv0c3JguSIDPfR4IxvF/yRUDipDqh+CIp3Guz8K3x+A8+5I/lj0v3cL3NP9798N9+yIx/b/p20Oz1iRGRG7w3bP5+3hvBNwZV+FOvNrDTKYHkD4atmZT6WmyDmcZ7CAuvwjMMfWDy5D6LXomc3w/3S7dTPL2dt8sGRP3C0/Ez3AkHMSkDXEhprcO98G63mJaW6DKchSQDKuC8ooOL+8YhU5Zb+X4RbBazu8yW0L5NFggiEJGIwJ6JMFIrV/0Eyiyyj4prsb53n0P//H//rv/8//+z/g/TcttGR30SU5+A116NCn2yijzzAbzyfTIC6DePRbjAAKchzseYI0NBglw3FMYaA4ajYcBPMpWcEjh3AhVDBnDTPjTn6djaOguw7TRV/oSDw49aeEDhs0oHukSY9y84/bjZ4MJfj3QJTUcuqRljGPuvjZ0bv6ibGGwf3JnWCvI8DNSo+HO7VUqzJVwsqz6KkpA1i1rylWXFgmRmR3h5IiaqpGXU51WBbMnZB780+f5NnFBV6AQ+f3aqfX6faq57c1qjo9La9aW7bYRU+bmpmptoQN4F5xCYPGetHq83sbRCvw7HfxGDpKjWHZEYNsBc+W9KtpcptkMhqGNyZK/nksCfiHiwgN/B+g8S1H4Vc/OyPsDF1zGFd+aj6L1jpPo791oufPO2tRr9X5qfk0egGPLzrRM1wu800X/oevliMXr+HN8i3DozhZPbsPG7i1xTJsFW2tPbCt63uVAsVNR7TZe2CbV/ejf7GQjT59YKO/exvQPLDba+x6KfJTj4/fAPLv/wLGC9LvMm7uX82nmteSvf+TJ3Kvbq0yrv9fcI41wF9itTLViyab2bRsqforchZiQHx2apGtzo7MdmOjgbulvH9VvaOXpqoN/nPY7t8JDxIh68CxWoFH39AuP14lIeDlsY14xUsDrsTBqROjzRvnuV3gKzjiP5cbfgwnvLwmnJEEUM7ydykpxwv/Vj5iS4xb2NhZrj5PQc81owjOWX1/CNtc8T/Fi3ZWnR5pgAw+wGDANJ4KB3w6CIyDqGKuatr2emYsk5VyKxqV9BU1yK7CmWS7hPrYShXPLYDLheliYZWGUZD2qienLq7XaFl5btRfemlmsroAI+do4PHQ8dCnG5HYcQ96pdTBZDfid2rJ+m+OBmoe/U0GEz4eHw3kOIlQ8PNxH62tOOS+8NMZCEukY/mn5ebwe5FPBX1aVMyPeNhYDMeJmfmf8okMoECXyhsEhYrWHnpUT+wQKrmyxmnq8a63rk5Cf5BeTmXpJ1zSce+hb1Uvhg9WFLskS50GW951lOVb8+oudDnhAtHxUV+HOKqXAFN8zVAwJvuWbg9D3wNaYMyhabT15qhfaYrK9UVTvbU7b2OAE05Tm56mcL+Ihp722H3AGK91nZLZuSY0XLf2/i2jsY7VguN5wMNyXVpU/H1WwmFwhEeEAktHT6ujAe/6edgkttu4EXgjKpBJ+5ns5SoeX3BaOOSDuc+KW3G1xbtWNdmyky0amUXpyfA5HeGdO9r5yZNq3NI92geqMGXQqSRmsXFsE2lriFz4SE9dzdJDsxaCTJngeVFTzgHjGpE1j0u7cCx2DxIf2nNJm86pbOhGkyqvqW4EMUx6Wagqdbpz3ReTpgf2gVuqvgsvC2KUc7kQ4xOZVHAjPWRgpi+22C4+qDN1NUizIknSb5u7NKqgYlSFpfGVOe6yrxhL3lqCdZJGUzJraLZmkHIzUISBj2w7L6WPrtyxIyPVSFO15rLh76fpP+eJ6ceh6zlp0uQZLLzgZamT1TP76HBiX9/P0JuKD47XSTLC3AaSVhmh+OxQMvBlRJFOBctzpTjstijG7Lr4Eb1izbZNSpXXhqD/PEGxlk1V961OTLGELt9ZB7iFYs4gNMrJDxsa53gl+NSeut7J3wbqAMaMH2PY3pjZo0jwBusyGS/I0ZPoplDxXwAPEcTDch6Pgwne4IsZEA1c408DP3cgh7eDV1XhJ6OiP7fNiQW0s4Fo39mnYjy0D2R51UaLc8XZ4G+HwniCc6DTIE+AP8er9oZZnnOUHwYTwLAyQASFpDpd5Z0b/f85cTwzNS9DeEAUVzwDkRNPx6aU/G2AP1eEUYWSqxRktxmO48lMxgNGwfr4Gs5/GDMbZ4SZpczmQ0zSItuKp3S6iqXDmQGhS6cYhEVRGkSgoH2M6qB1LfF+xYySzHOCFQy5kPERUDfJgQDwIdARB0qHWSDhzab5He1Yqept0h3RVm0JS3040y2veDhTNftULjGhvwiG6ldZQZPn09vYcwDKdgSH57CBNr/naUjyfLIZ4u4cBvD/Jq+3jAQ5OXEq5EdMqu60k7tgUGXgJTslp+VelWveoeps8mhD3NP7S7IQQ+SwOdlbLXHAsmfmCMmkONBVmebZo+DgDSppd2Nayr8N3rN9MiBEDAAosGlgQ8CWy66DWZ6dJ51gikQDXk/m4zKlD5ewowqTIBZlMisGrnaKm2Y0UPAX5FlUMTXkTzvWuc+L1JU1W1YG3QLoqkN/3fJP9KStkVK8i2J329TUE4MX0YU5ZRHQPDwY5T2TQfeHADi/jgDZ7VN4JDPw7bM7kXMIF0xla+mIgXX0cDo8+Vb1YLAO66r0jkR9QM33+VRUyVz6LBLzvuqro2dAs+tvaiRTgzCgSfc0AqmRAT4iUKYrQEODfeLn1vgU954VdvLDiiP/t8F6GWCYG2a1Hc+pCgaF40FA9F5m7IoLeixijDlfH1NkXAlHGprqr1WwXTLCgwxoKpF3zDWWXqTDYHaVx3je5ck/5zBzOu1ERjC+epjOiDlxdVON1NqtvXADDYIvQZ06sXr3yEf3zhEqYUci0GgwKy8pbp1kL3zBiCgk7qgNOdZC+LPfwYDqVcx2c75QBaftOytYQYOhJlDE1d9WK4gAZZPorAuGA7gPCljEJU9uMBIkOIfDnOMbKRgBQYK/RHJS4bxucmLT4VWWV3xs2s6iubK8rWr1RnCQQVTHcHRCmTwQHmdxUaA8FXLOIW99IcsBcMdYq/HlO3UtetEwotVdR/zHKv4ZAlX3vCvYQ0BKCitIw+OYJWMEuB30yvZHBljdy8b9Io/6rGUdQR/MRpr1uKnHi57tXjzlGJuHtdGra8OPyI5mzxpMJYLvQzJG1rLZ2OX7pgX9+APjbL2mbuwtOuryv5bTr2sadwPpMBsL1bJWtgHsM5qsvLFsLrmHtePy0X5bPPwsH161Vp7ypn8us38+PO7Lk+XRTb3qz9Gpk5sZyUBzeVfg6E1aYGpsyTdzcAveyTKZYQI3+Uhk9Tv104kT/JZvZp9dwYHCYdosRCScwgTTTQKmdDi9CXBMcP4AgSuv0yHwUGU8K8ymkKhdM+pIqhbslILVopvgCzrSsrxYkTHoKKTSKQcNj0c2/8V5kfWdIn6W1JMUdEnQX4N3y8Cfxdgox+Ph0LnCJcPFg8nw/cenLvUo+uw7dWX8n1GgSrNNMm3f0kv5Lwd2snHiKpjbFStUyQ3d1BRD1tAHf6EuTaHW9zK8OleUYsOteDyupFERA6qcAs5ZIbeJxxIiPyFRUV22hD6Rf28vq3bcNYZnV/N6B1Gu1mW5We0dFAV4Byvy4bmRG9VNyYp/h/HMD7RqUS9Nqb2bxq11fyZU+aduvq5cM+Om2VB0rMr7Hw30rPrH+od7dWY92aMORTqrun49M+Ab0SyEvlSpGlz8R8muMoB2W2XR8gzO57ldKUY677UlxOrOpob12aZrLmJ/trpqK4StjqqSzWsECG3RZmMb2J0kl6lEbKOe8QuGY7/ZEqGMwvHESFuICXrvCxOtvZSQrQxOkCiPEdHF5O+5IzdKuNL9AyOsH9b93X39Gyspafq6y+Y/LDTbwXLPcATxrY3hVofKwxl989aSRzP3nIJNZp9BtGUBVQwjuMIzIc4xS9sEBGKQcGlnCi1nBwtezMdme8SOAIOS5kEBYx8Df8FQD67iz6hOzYKL5DoQ143OkO0rVKoa16KzHCU8G/mjit1WIF+yiamjB3EBjjlNLZP3rGHJtOaIN4aD9NnjCCgYv1Skr4uDMebvAQjFF+iNUi5myOIHWzcg3FG2H9RzpQVpMXytkRZ6fTrKs3QktWvp9CLJcxSIlYr6Yv6vfy1IJUJjjmrmZRIRnZJW61+Hbq7anv8LahTqXYYl4+9VT5jbwhxOixkBj5upB8oOvV1S2ll7xQLeu/ZYesTKlvvW3GGcbDpUia+3Pyuy4rqWNX98adiOHzqKin9a8UTYh09WotPumfXD7gKKPgTBVXaPynjT1uk5NPn3eAr/xSia1o9fXif4Khe/3sQ5/BpeweP6DB/TMb1dfPn7HCsl8Ovv8zE8Yen1+SU2BGLHj0AKZ/AMktZ5ksPPd8MSfmb84232GeuKT5vJUP/Cq1zllE+LzlnbmfK5e2uUM+EaPFui9WCOpJosRdwTF27EU1S2j3VWr7DdEPY3IrUouRGBxhsGYKvP5iVdMVCgWdG+GY4t9tSbyoQhx/ATj+L+eEbui/jwS99twPx9u1VxnpYzeoOa/tnYnAgfM6ToHiUlbfF7Z1PrhQa8rBgjsbJyvH2K8ZS/t1e+ozsWB1YSOGkwHvN9BnyUPeaUFZAUFe+FJZVbAkv+vgSWAjtYxQzHRz2aLIVnA7nZRzNA9UyaYEYrjJqc76M4l0oI4I28VYr7QPdO84iu3zmMZpz/ToFnOWCY9Xkwa4L32ptTPW7LNXSccJu2e7Wa0kes8hGLI+nHD9Gx0AP7YaDPCQnc9vMnkh/abrXcfn1rBmCS9P+S0g5++VXaLhvwaKo1pdbCYvQZSMsJGFldbLxUu/4BSyD26aM249dSCLFiKy8cCmFKaTIRXNcrpSlmQQzBlukku6rsvZrLMDDZ7u8fqLBY4A1Mk6pI+FDfiMYMux/YY3dHI0kgTZ0qEM7L13XxiWOhMx6bOuPa0D8qdSxLP4lk1jUzgnFJzBSH3FHlD23ZiMwE9qgYwUplzN3zZwQDKuWw8NKgpJ6kZuQh4FbsiFP4vpvKjPtb7eg4dYeEupdWsFmw6ZzrHNh5sXeGt7e34TOgTDtkngd+IdrAl3PLimEwePerMfbivEi6O5NE3iOk7/PAS2kMS+2+pAzSij8cp/jPOVDuT+w/Q3IraVjJ+AyCakE3kpFfD3s+yNbm0zzB9MF0uVJ2XmR4+5DQdgexvCiUvXcoqykSp1mefcbE43jDvbTR0iAqN4/Slev64ngeziQpr7KRHDeILyXd4RtET34UF8Bb5VCvn4KAQwXpGvjK1ebc1D13m1P9gSxr3HLGWnkahkHbT88ndKtxMsCFhLUV6YDdcpMDtDuMaMgb2XTKFv0PeTybJfkAHU3YvOovcHp78utpfjo9e3KRTtPiKhkNCDvCuklQZ9UbXnFUBGiCsxjTP9LkehA92T+/+SVZnGdxPtLd4U21l+OPuNIfcQuc3lXByp3dA1aFJEsGxas/2WCMxV35KrtR19C+RCkq//EURJT/ANk7+wEQoSUwYTl0PaighnPPsLGjgVFaXAgb4vvQvtE+u55CX+7ssGAHsETopskdpAnQLc7anmFRG3JIjEn8yrm61r5OXV4qXZOUcDGrAl0Oi/gDvJFwsHrTPFntfh93L9a7r2FwWirTw8Om7gWYbPAEFgLzGUOnh9nOtHy61uQGnLl0ejL/6LeBJGukuSGfQKBHqEweJ10k6JS1GZM/EO2WNqNOkEzidNwJpvMJnOhD2RpSo8Pjva2Pb9/v7iJJE3hRBMlnYBBIzcZEj3MuJ0O6SXOcZZ9Q+EtHkQZAU88s6J5jy6s3FxcX7OTcE7xktcjaKt4vplyofBD7lCwGYcy6pZvTCJN1n0Z4LfRpRO0xfTuNtoja7sDC4fVvcXkqTSl0NvlXuImtt8ONd28Pt94efjx4v7//7v3bzZ23P3883Do6HMBWwspyK3VgK8E5RXXwevKPZ+3Bl9O70zNA1c4Jqav2k8v5OM61w0qBr5KbdzOCLLl24XLhalXxh5PEL8MfwZdSSbnZ8Ie92TSDbOrPemvf8Z4R/vGC9J4QKasjlej48DDgbe1ubRzuvHv7cXtrfXNAN16ri8MbcFqOH9nM1ttKK3BYF1mViAgSCWfNBhUA/pzOba4OrIZ+vzUdyUZd6ONMLdoiFgVG7nnNQ1m+Wqz6vr4CdkDruy/IFwjvHQE6jmEEgA9dYp+KaTxDdq8ffEqSmc7a8q24wAQ5HNilBWxJPPI5OTs0NIbjVfIBPCzpWQzyUzKjGyrT0tiszKXTfCuE81JGQCjMwfgWqkCQeFAFzRwu6wo2PX8WsKwUuKfnmvrqNvLHxRGSyYpn0n9FV5Fj5PS+uKB+ZzQId95svTQP+7B/QN/gyyQ5EIsXenwGDYaUqZTrAoIX+vIXeYUlyKbKXCxZVIVCLLVqgo3HAXub4RU3paB7ePdjl6yFojNiNZfck06XTC4KeLrm21HlQ6HuQo+Zl5MJ+IJuMRunZfDNf51+U/HDUgRGciyvqX87dzA3aCbVZRLF709Wzwwmsan2/VYxjGfa40ge8O1wpc4DqoGTe9DcCbgf+VRR82ZWflCRL7hdUQjqxKO4jD2mbr6210STfo11vv8PseyWKwb3L7UTJzvvInS5Akh8yNMyWR+PEXubS66MlrjTTSdJ9FuRTeHEagoO5DDr/r1An2viD8UCqtlAOUP6pEPu/eHr77amw4zCa1gOkyRagp4HXN0KNfsARjXw7pSKNm5KtyiQVd57NTJs0rCv7jqcSNnR9BkyK7AJBSv58aayiehG23o8mqfxHBYejWkCq+CflWI0BLFhheJpumopREn0+riZjBWuwTPRovpOhnH52FbJBw+bHpzAf85kJ3j1LG4toTgLYR+OR4GlOhOZNjX1EWKtupw2CtVxt58ILB6h81ghPJ9RUsZolSjPQLy+icRRlQvSGuxsFp0gmwAdwSfZFvqGsQctNILIQIacYn4+BGpZsHQ+hRUMgRW+Jj8a0TfxtWa80bc8hxXJD5sSOcbElenFgqbKM+vQ/PGUViPEeUsZPR6PGTVJQQtwjFgd+BbGUjTDlRUalKu2xvt2klIJa82QZhFqY3vz1y+nUev0+omcakMRSrGZRC5I2ft9HQhoCLdSh8qophXNstuuxPVWKJo+4o0jsjIICcFuCrS0v4FzrhYSoNAUsXYqutPXIuNspaxAV2qOl9vXnnSmkyd9pcg5vZc96oTdSDoHD6KbmCV7BpT46e+n2WL9Jd2mQTyKKqsEvRgH+jD0UXBkConaG42Qy9gWSS/Qe1SQCi97wk5YIo2v7Vlf3/66uklPdiOmo2m+67/vdFH1yBFn+5Ljx3MEiQN56SlEDoGKU9Def0YmSGZzpOtEhbHrEwdfSO9WIpIF+1LwACI9b35RtVUa/m8esKA3et3mYCuXUqTVr4rcaUizRXpIMRVUaHiXpr4xsbOBCE+7mmJrZJJwDB/Ez9dOkxh4vf9ry0lCYEoC9aVteifFg7eURtYnGby33CyKWpOOY44UNoW9A96+0V6ezfBqrKQ4CUmNH565WYqEcc5bZeM4PNPsz0/qop8G0KlJ4cvF8CmdjtiQoBZ/G0Qx4Erkz120Z8FvafchkSy0LQd2TNLvc4X7832zaM5EDJ051TrpSOcTreau95fxDc7Ab9fbCxMqPO98RwkVqu7evzZ/4xSxXy6Sc/Jr+TJBXu1LPMvTMTwvvvw2nybwn/HiSzy/hJ3zpYDTihxSvmTDEp1WvkwxThwfRsmQXVVOR/e4ojiAspHBmK3hvqTojd+rRUxcxZo2w+9kZJnHEWyt1hHs2dJotLiEf4vSCGgSIWnPlrg+VgJy60LLfDG5dF2HE4hjtrYsxsnj1IEGvHqXDvzqcejwjYu2fNsjwv4Cqzqgte0fDbg/MmRzz3j5GPXit9VRq+61vhNCKkUD6Q5BSinkmJobZDKuo4XLCNsHSQdFoQ98300lVwNHiskbZR2i7NqqXYcUAPEvNaRB+1eIzDFk2Va+FbIiHrP1FS+NirbuhMfnjWNUItkBusTGAdknEeznSXmN5n8R6TPiyxyzccFiTxxcpDfwVnIk5D0baXVmikLd8IosECDSAT9CVk/yImXf0SuPfopMnYVt63T4Jrn6/jgBnj/hmwBFnxeFMxKp9e2LNRtI4HjOXC6SjOQyL3emaBQxmgrrhutFSarymAP4Pjx1LoUSOQIehK2aZSc3E9nBCg8yMqAoF3nncoq6Y3KtJmddTtYsL6kd0qXXtM4AVcp1MeLY1ijYxbjwXDYkE2FQ1+KqbQSMwkXpyK2w7f2OKCyqmjprk+ZRoW6P8zGJ+4N4gjIXADuReHkXxgxKViED6y2mJBvjchN0BEyrspLa8DLIFF88OrE89FRDhW8kAkdH7aYYzFEXK0RHrSc8V6P4QhU/VsWPufhxtTjfT2pe/XXDt5Oa/i78YeFwU23t5OUduEGXaoliS9zDLNpWA5dPVtO+nFMLHq2s2PVWNKDDqOA704Cy3CBNWdinFvXCte4PEhf+TaK8ddnbT7KV5ec3zGCmDgYjlmP7SfSicmbXmzS4EZveYYiZo3OtD+6pC95ZGlz6tC64lDWODJz7XNF0TIpmB23He6WodNh33b6XrPv9zGq240ywGaQLdbhRW5Yncx06/cQjvEMZkzGQxydb2got67O3oYiA0M5GfKmxOL7NkEz9yJk6ZIggVn6vLYjYaPN29W7laauDqSNuey/f9u46t2v4j0jZIValI3DrqKOQTHdCkYXiu3wwogp54WfZeIyrjv/KJcdn36Wjhi6lTpHiAN5SptTyhBWU4cHWKz9ULzV6BhltW69Q6tyn1vDniBceqHX9Ctdfvl1bup0GB4k2EFvaPk7/kcDhG8OpXFB0FFB1IA73CGKMPmi9QPTBhdQGaLLcCfShBDACY3BRO3UDb3mxlOm9Igdl8NRzGQppdHAYsUBdNAuIBF1sYcgnUbAFm2aBtAz+O8dg8TiYJtduW4ZTJHLIxqYCDlTEr+qpklPtClunHUw9qI8vp++Mb5VI8QeQEYGpxOKbwdH8nnn/r4uDVDHelVOhDg+lIzQRJDZymNHGTIgQO2IXP2ghPLga1qKdfYaK/slKQ+qvigFpqGxN54Z2VEoRABwxEoFexR+1cVwx9CJPiiv3kLz3UPw20A5HpisHjzBF9JX+HEEZf0oMbtcy3CtzF1B6DEDZwEwJK3mCvwUwEtoZk3nJa1ZmILyRTQ32E46dbHWYVFGKVvfYKImGwb+fkgU6euHjs9BR7T8q0lh5LCcliAFvCqMt3x4jdxDP3jKzMDh76qpmT/H7VksbMB+A79dX6RjfE/BwyRRmKkCGNmvlYaPUmMSwbXbFxrHXACxVvZ7/kiW07HnPceoASdskRD3vsO2DVDKxpDhEOVfYFVhxOcRmZQMmM0j5BdY1R2j+Zh7ByHwuG7eLOexD3VzEur63qNOKXCgiBbBjSiIOF/OcEic6FMtSb02SfVFXzZXV9MITwHDR0NVgs6PsyIcTZRIrmKkjFMKTRzF8TLLQAj0NcJoLaakxW3vL+edmmBzNSPc4W+DmptGXV5gRDJ34g3iMs10glUSnQidx5yhBX3M6DQam4u/pWsdcS6ELba+5SkujvnQS1FA/NOz/zPlcAVTnU3ljMQV/CZrXB8BkMwoctiAOVAbF8GXUp7f2NER1f7MXReaAWhU7dPjib6GVt8RH6qhLo8wfSNIU2Aw8Mjac/zBRqSJqt3MlaaWzD8QF3ZXlVI6zFfcNQQAVEs4t4YF2i3qFOwU52pG1cMxBHlIouC6rpI4ST7MhghO/JxQprskn8ZPmbr9vzTwIQha6jqaKf96KMk3D0RskzfjJFgTrlUf4eTReaNL6KAxxsEQLUEJpXE/BcUSK0KNFv19zKaTswiLfsnmb1PtY/v8ztFwiqW5PR/NNRI4VAIrUW5bIWyX6OkNHRhces0TiCaNxmh7Z3FARWdCxiebc0hT4OV3aM4beHDlezhdkcbwiBpJhMD9njbsCRI2PgWhbucD/f4UjpLRpfoYQM+e4HCEVr2UIZXLvCkeI99Lb6+FhAgGcRCiFzMiroGUUXn4B5Q04mrs7sChBdzeFcvHYctgxhNLuZgLCxpQ7WuLbU7DfeDSbXiKgLYlkPu3uG+NtaniLxKv4W7ONc5dtrORHE45VdVEx8vDwpa5SYNIMTs4OKMC9RCoi1U7pEoswEszqQgF1LsKqajmp+V/KG00Bemxp7mC+7KDXXfu+E9DNNxgo0oX/PO9z6EmAKu3pCL6QgZQj9kKji59BnMopJC8Oes+7yrBrelEHk2SS5Ys+Xqx6Degrtygr0FX4CMGcr5kxFoCzN1tl8KYZswT8tr7TtTNmAXyhxwynLX16iZl5US/TwbS8fJY6gZTGmLq9s47uv2N0pTZwiUrKwWo/aAg1Fj0LZQKeBeR8AK+YaxDEvaBSKIdaL1RirTDsU9sYlkdfRullWu4DAU2TQmboakjqTn5RqiP5Vjk7V74c6EHLV+/l4EXTItvgHuvftZsTy3dNOuFs086SpIINzklI32QmbDctoJt7zr7BQP75rjuQhT3npFqGWj8SPmdMQOpNq3aSaIYJzyjl44bSLhqX99bw6PLPCItlSx1OhOJMMjhXWWNHerzpgtPwRyKBZCw3gt2aIBpQIMk5amWYaDUIGxiJGEudiVap1+UGmlUz1VdLWognsKbd9pcTydmssmRfem6fIAwQGTMfMMiNYx2boPOaAIOpMHNpxgQ4zontYHgMRaI/zwLgn7RgVb96KjDZOLDGRuRjBcjHiqIeMyPffMeAoXo2yEUdyEW6e0R8g/qI2zWMVdEF6KfxmRPp6+9WmgD3T2ZysOdmTk1wdkISx3TYcPRC2dun8PkZ/O/53eMW5OGg6pggWE5971lAh975sNTCUC6mcgf6YcdmHZEPnukCJY50X3kSSFpj0tSZhAUvMfc3QUews3Ru+kvUdNp3i/uSX3pg5t8hrmPf3D4t1HvpPRF+3S7xmVn4vHiJWUakR4GH0D+IdKnD2vPJPF/b7b68rEe/JAXOC586QEVzcCQhkXYpeRTpTUBerniDDFtllADiI1K8tmY7piVUWnpUixydLK6hwWtbhO4gFxx8fBmn3rSnxs0sWskqLqG3SJBBboz997V44+NifOsoyJ++fEO8ICHZWWuTIJrfmSLqArUUUaBFLXkobLLwYAJgs4G8yzmPrXyr9i9sWKntUUY7H3o8DMp+NK/eayK5Tb5fg3hNI/eq4j69ll/+SEB5ah/mzNfwuUAcEXklFbOMbxoKDgSXBDICHCmwdbILviHExzkZqWbF0O3vfygeV6H7FemtHT5W5bmtAtGX3Lk2JaHByBqwRtd9NqMg6c+sPOECGqZC2YtTjvBvMv7V+/fMr27u58vSzP28tKaT/tmsWc90WiLJ12c8Vu39vry/7t+jWMta8cr8I1rxwVrNl5gZnjaPrVD4nZmtH0RW8CIOqdARFEz6t4KsH08Lg9mgHBpoZD0H2QbdHDEh6hQmMkP7Q+Q2vJnRQQpzU+TPiOSJywB2eT6OF66fgXg9cBLJP97i76Fwssu60Car8HI5UxXzi5m4kRUjJ+AnhUwCIqqFSETqEm19kKRj9Sd5TdboGZnHVB56RTvvp5l+1xz5Z5ljq83PLXun709IXe83NrYODmxtDZv+gkulfdJKsRyNL3Qi0SVuYr4VHS8PZxT9br2P78+83Mj9q6NBtlJoqRxtF71HSqHG/cnh7CVZvhDhgaNHMJQIwT75USAxUoqSMjO9Azx6DpIRRc4MD81SQ7eFoWomfPPvHkc78++PUAtYWrtaptEsRAfcU5/oQNu79Ox/026xVGD4ykX23aeAq/wycNe09mi5H+L3HismezWvqpKqfnZxIFP9E0suqEoTZENZPVx5utqyHPj+gHOeVnRu6K+eeu3CdAqM2F1OXUkgvZIoDoSdqsRZNSNt3yhAb8BuNsyjkhMIUtqZ7FL5VGnjmBtt8W6KqY62JvMx5kQojIR8Ceaj0xc4q+hDO7tPAnyZKCoys8n0YCfBaXnWHtE3esb0Z42w9UUDxZPM0Mkic2eUrk1g8msiht89HbUbX35t9tb+dhqt0v/3vqDn7/gKL555iZ9Ds0kzYEzftGvCaIcT48MqdNE+Z5pwgFGAfQZvK44ypBHm+1XIumRbpVS9gL5Swq3dJL5wbGLXVCxY33wVJDfJcM4iJGlh489xOiYKarlyCCwFsjfQnejvzs15VMW+dS6Zfn4J/X3cOtrqhBsvT3c394B/SXL18P0pNB7BcMKOYTxrHmCWGWFIwzY2t3YP1z++2lw/xnxRr1tBKKupiPdsisVZFMomEzqWuUzQ3crzLF9n+B+kY9oNGxYhcCQkbgxlUD2f9kC8Fv5DTmAzAWnJLWXmHTmeNfzort3y4BIj26DqXq+2nDgWuEC9DO7xMhArgSeihL+EUeQGKxtoijlKBT4CSepyPrf1okgm5+MFZUc+WIDUPIn2gWJjuhm+SqYQPx9SU+Q4NY3XJ6KVCGTzHG/cEv9iToWO862zwVcWUJ49u/czb5s/5/HsKh0W0c4kvtS3m20CgURPvbpij+7nTTJK4wgAiP/bQi5Dj/01LgwxzA9oVq5ycRgXcFgIsNll+eXWDTRFiegoVv0N5TUqmp78JPr+gXVqVgch7hRkTU2HXFu9x0vV4hyqYcBss2VenbccXV3wj7NzxC0WF3aB/ZrjKno/PwA4Y9HAwMiQsbyrIERHyYPQhi6cd0uXDjM35gvmUPAWPNlaU42gVaEmRioWaF5vUdFNAC3DCX8lBVKXFFdjGSlwTtSuyXbbmCF7lk8HOokoVwi+bf74H3Tp6w+YEk8A6fQWM4iOfjg9oNx5c/gE/2AqRAzy++Hk1ztMf3mH+Ubh5Xk2WpipRmXLUEu1R+lmxVg4CZk/w62dKMw3mrASzcdHNLAkHrYBG5WTdzIP4LAHXFnlUcR3dh5FHjFieGXEWJhSDr6mz6cnze6PCMSO+Pf0zPMqbHnOce7AyCToDwjkVHdc1mFi+vKKRPvzWnUuuU5SbZd9qprii0l9ZZ5V2mMJnrxUKZbvhu194m5TerWoizMfueBPR6EaBKGaW4BeehbIn1mWSndCYBfXu/8Zd/+12v3+YwSYu2Ix3jN17yLf+W1lmMUDXxbwJ5o1Z3SVjoCxHjBq6OR323FxMM8v4mHCOYm/pAVa2RfAm+KlkXDsnjZPW+LbBJMN6+sMB6s3J8++O7NvAGkIDddA5q2kfuW1T/W9UwofQbutQv4BUXEZqc6R2yoLJt8ISO+qqyecDtNRy7zUr6oMxUQq6aj/ju6ZZ3Sz15sok8KJQ0YJWladKkplzRMwkcDpq9DO/j7hPKNp/xVjt0DRvggfzzk3+02fs7TLz10zMNQlvaLHTcy+xqTKJr/aQWtPeVoJGiiyKooAbpuGB0y7veyzqFc9usVY1MGsHb5wJdQveYMPXUQsV39lmE1ORWq2U5Gb7TSipN2AgZy65k2cThvhPfcoY/LGmhDZa3GZoCffRWOIWsz62Rl4X50n4Q6nVuDa8k0FDsjFm3Cwmj1iUiWaOLKyNuj3+gqkfaZ4l/qbeCO+vxL0zyjArwQyWXDE6T88xpebs7HRf89m82SUzeHNWeOoox6P67Jo1N4A6U/FL1fUvxHsayj5HWK163voHQm3zAeJAN7OyHZdrI4SitTk0qHWKwuMjR/5VhA/VJZdvKwsZ02XCqV9u9sPmT8P6UWRGtwXMPiokP6IG/5oYfSxLHWsX3ApH1qrHD8mZqNtourmyoodTTcPQMiIx5pyCiOEzZYXVGggCutVblb9my9hASg5dNhqRYd5OmmKpGasNTIv7uGhBNdoec4uLiibuvAJp4Cf+Yz8O7hTmSDr20AGC8kona40PwlqJtuY5dlQ2I9F9M84xvQZGKERz2Yq6yXw++klXR2UqcAg/I6e7Kh3DeYzUUVEDAZ470TOOjkQGM6Ni/Ua4tJFgXu/L/MvmxfwGNK8dzFLhpRHw97Whc1q30Mq7EEG1KhE12Xsg86fa1To7/IlWvSOnvuvSUUpXvGPvrzclod2Z+Mvq3QZH2jNLbxrh33tM445TtHzuB9MM7GgIuqguE5L/iHYMyyrdL7cBfyXQ8W0/3hhd0gZ5DfT3Dgw4KAUS+GyAVpd9VFoAiphwrYW586VpdR6ih6WBegRONURYavPhX3sl529va1NmpBajnb4EmHl7hbEZ0GpgreA9Qg4NIYJHMdoYfbcq8S9S2Dxjt5PivnYn+ujihky4+DBpxQ9QFzTxVJXC4KGTiDc7VIoVDUXnLM1HGxVepzZrDI8fzu+K5qNpehb54t9L7rXYc+OSxhUAxY0EgbmFnJaIX0Oqls4SAL/S9o9qAbQx1tz0JaLQZaeaAj/iPSm8IxKhVEoM4VjAqLsIx5T1BIPcGtp68FYa89kYyQj/UsDo1GPg+QhA/zNJe2osyz+eeiMf/67ss0JNEO6h4oSehFKI0Fq/mRfev+AS6K+BGGrxg79B0yRbGQ1U3QseQHFEI0XOn9p3S3nptFPOZh5h8qsC5xh67MZ7wo7OKwhvUhGwu2j0kZVhJNpSZCabMjqKtGD5IB4ab+uVYUXVpvitHv3dosdGQyK3IQDwOOx0Ednh0AMhd0X8Bzk4y8ZdZTLQ8HWdeJdhIeDFcJGDg4KVB05OzaQWSkaACPZ3rSXZ5d4sYo0jlk6ziuTUPD3aD8D3iwEchGNs0sj8/ByC9qMXlWMZ1ZqPc5vhHyiFOSFZtrblmVyKrNZSyU0shrlSNRUmtd4u+H8+41UXLiIb3gB4Z0ThkqZpbvbQKVEwZNGauSVRKOLf5Ay6QsgQ5eVOG59idruwAbmiGwOn+5g6UrTL1es5/VxpUydCd4r6JUDvg3WgQkBPCrKtJyjjw2CmKPNkpu0IEu8ZCf5U/P6KgVYDzk5hHN5G8vGwT/nWQmsa4dwnQfHV17jIMjV+Xzhs2irvPCSsR6E3bcZbKssgH8BYS8wGqm7RSZWAMteNk6Hi+DVAjNdoV0Evn4DO++bQOC46Psb2GXqHaHxN7dr+g0y89/cPtUviBn55vYZvlH3peV76Si4fS4c3AmoEvAMcMNe2CEwdxp7O5tyT7HQMuCF3ONfPGS2yxr7be9g+92brSCcZddJTnIF22O1xLGbIloqMMG4aY0OygVAYFsoMTHn0uFVPg+6+8mImAfoHOP8Ru/mJUb3mn3y5sYrcTI4UUtM6FytRzvPU60ogY3JuZZEhX2+q6DUSWsECALgPkdjJRHGwUUMkxEWdExnBIhXdoIiky1J/NtDcBwgODjrUYlhhuSNzxcMwEJj1QANjexRcw1jLqxMLnIdom0ahC1li29V2Rotc4ABY+E8ITfeyZncekXN/iL+RxTxXq+KWd4z2gSBdIwolF0ZUUWbk9F/OqaUkXRbEfkaTNGaxUdKniBllse4uKhLJ8pH+iLz5Hvt/or257DtxB2UfCMNu4p8G+y9+7C1f7C9tbv7cW/9ePfd+iY5iXTWjLlSdUOLuaZnujPlaFOx0rN4Mc5iHcza4Pd7ztlTZZ1DLhjNip44hOruAzCa7PDITnpnj0v2zy1Q7st+I5uX6JxrZMIU0hkuFFZWSg0BgnboLi7yAbDJVJ6tKNhT2oyKJOeJIk5VfK41gld0/ukETctlX4ehlwflqjoYrUlUj0bmnyzVkXM6con4AoU0JsHdPJmNY5BawpNfDSNS9yzshB8dBr6RZ15JxUCCplA7dW9XX26u3XWBwBNdhnm0e60O9e1Kt48VrHAUD5OEbOJun9ISUtyeieYB0QpPcwLpfHz8gYA6t9lH8jughvsCjxSF62u2YrX/Wl7lWZsb3cBkICiIPEJFAwc+zwPeSeK5M2qHrWraPH9eSd366/Wd3a1NVMeRGtDshfD1Y7R1Q5esZdPoDfSjrf4WeOQ2fAB8tuA82ECf0l5fCQIADsG+wxOdaANfz67w41VdiPDonySpccUGtip+jCT870k2p9VHAuaoQBIt13ujC3oo+/AbieWfRwCQXdRiYiRwKxK5V5qeVdEmeKfOdlzgKtw3LrcauoGiaAxVfd191TT0LvB7GDcSiS7uaCQeeerkJC+y2Nun6xPnhXuIXZsCFBfhC2j8cKwTpXTjrkBVG/lLgpUYYh03oJttfRHX8aALDl3Io/a0Nc/7dQVyKoaWkxtgCxA/R4I9F9YVBpJ8ZxST0BcJesSvZeHqPN9a6mB19VAiEQp6nlAspvRwj0UODTFUcvhFdlSzxMydsdTs9en2Op0rGidmUwNeH4SQrlgEF0irNWNBbmVdnF1LqmlERbFTPFWB7NeTRjmuryeIfIQejPHWzq7pox2sPV+tEmFDJ2UxNA8nozVn+oPomfvtFxgvMorLaFlFqSY2mKldc+qjK0lWJFZdR0t2EadjVmZJzKkqsGwkcdRhWs1mNPEmiYu5bkTtjqB7MJ+0IviPo0yrryt2k1vzEVd5mSIAM3/Fg25fNGDSkheJvXjcTYz1FgoRtL6+v767u7UbbGxvbfwSaA2gxfazopVVfrxeQm8nh8cL0hGLKVfb3JeqI38X8sZ2s48+h1ItU0E+tVWQjs6RSk+zWrVj0xl/V45fTqTjU0zavhhNUVRIx7YEjh4zSjc5oePZEWDfvNvcMlbK1P1Qnjaqo1U71bxjfJxwQdRwhkYReitzXIul78oAHpBe5CsKB7mkVNacmGmejkusdv7nZGjCpeI+A1KLoYsrXs4m7wirTgHmyrPAGXY0Ghume5m1BSvQIYEPmGj7fZEQEgiVUycQtUkj7UJFnxF2SEb9GmnCpn0ZAqsQr5Iu54uQEGTBY50XX1CpxW7LIpBB0i8WYoXy2dFKqnbda66bHt2QaktglXHZG/kTvGZCLR2ASDv/179oznP1r3+hEwmRvm+az4zalA1RMS13mkfTL5XxEvcVkGEh1HglnT7Tlq39/Xf7pt7ArtoSxTaNLNAwGEvTwKZEXPv6NXbOW8F9LmHWzFY0r6bmavBsf5CBSHF+f4hpSIqYXqAaB/pDTkJDgW2JEffdP1yI8fHh9/xxh58XvQzrSNMIicMDg1S+gvFiFrNWuOcNoOmwtd9likyL0r9993Fv/f3BFrse9UJ/KTwPDHInCV3ngeTbmBwlZiPFEUmc/G6PxM2tKcVsZpwZDE8M0j4rKP31L/8bsLNwIJgoAQA='));$gzip=[IO.Compression.GZipStream]::new($source,[IO.Compression.CompressionMode]::Decompress);$output=[IO.MemoryStream]::new()
    try{$gzip.CopyTo($output);return ,$output.ToArray()}finally{$gzip.Dispose();$source.Dispose();$output.Dispose()}
}
function Initialize-LauncherAccountFormControl {
    if($Ui.AccountForm){return}
    $button=New-Object LauncherDarkButton;$button.Text='Fill Create Account Form';$button.Size=[Drawing.Size]::new(195,30);$button.AccessibleName='Fill Create Account Form in visible apps on running non-excluded emulators';$Ui.AccountForm=$button
    $button.Add_Click({try{Start-LauncherUiAccountForm}catch{Add-LauncherUiLog ('Account form: '+$_.Exception.GetBaseException().Message+"`r`n")}})
    $tip=[Windows.Forms.ToolTip]::new();$tip.SetToolTip($button,'Fill and verify a birthday and generated username in already-visible game-app Create Account entries. Runs emulators in parallel, skips excluded IDs, and stops before account submission. Stop automation first.');$Ui.AccountFormTip=$tip
}
function Close-LauncherUiAccountForm {
    $task=$Ui.AccountFormTask
    if($task){Stop-LauncherUiAccountForm;try{$task.Worker.Stop()}finally{$task.Worker.Dispose();if([IO.File]::Exists($task.StopPath)){[IO.File]::Delete($task.StopPath)};$Ui.AccountFormTask=$null}}
    if($Ui.AccountFormTip){$Ui.AccountFormTip.Dispose()}
}
function Write-LauncherOriginalAccountForm {
    param([string]$Directory)
    $bytes=Get-LauncherAccountFormOriginal
    [IO.Directory]::CreateDirectory($Directory)|Out-Null;Protect-DiskBackupDirectory $Directory
    $cmd=Join-Path $Directory 'create account.cmd';[IO.File]::WriteAllBytes($cmd,$bytes)
    $text=[Text.Encoding]::UTF8.GetString($bytes);$parts=$text -split '(?m)^# POWERSHELL_PAYLOAD\r?$',2
    if($parts.Count -ne 2){throw 'The supplied account-form payload is missing.'}
    $payload=Join-Path $Directory 'worker.ps1';[IO.File]::WriteAllText($payload,$parts[1],[Text.UTF8Encoding]::new($false))
    return @{Cmd=$cmd;Worker=$payload}
}
function Request-HybridMonitorSetup {
    param([string]$Reason)
    if($Reason -ceq 'Scheduled emulator restart is due.'){Request-LauncherMonitorCleanup -Package $Config.GamePackage -Emulator -Reason $Reason}
    $script:PoolSetupReason=$Reason
    Write-FlowStatus ('Setup needed: '+$Reason) -Key SetupReason -Emulator
    Assert-PoolSetupTurn
}
function Complete-HybridHealthySetup {
    param($Record)
    if($Config.LauncherVpnOnly -or (Test-EmulatorPoolReplacementQueued $Record) -or $script:PendingInstanceRestoration -or $script:PendingEmulatorRestore -or $script:AppCrashRestartPending -or $script:AppAttemptReplacementPending -or $script:HybridForceJoinAfterRecovery){return $false}
    if($script:PoolPendingRecovery -and $script:PoolPendingRecovery.EmulatorOnly){return $false}
    if(Read-LauncherPiaCaptureRequest){return $false}
    if($Record.CleanupRequest -or ($script:HybridApps -and @($script:HybridApps.Values|Where-Object{$_.CleanupCloseCompleted}).Count)){return $false}
    $base=$Config
    try{
        $instance=Get-NoRootInstance
        if(-not $instance -or $instance.ProcessId -le 0 -or -not $instance.AndroidStarted -or $script:NoRootReadyBoot -ne $instance.ProcessId -or $script:HybridBoot -ne $instance.ProcessId -or -not $script:HybridApps){return $false}
        if((Get-NoRootRootMode) -or (Test-PoolScheduledRestartDue $instance)){return $false}
        if(Read-PendingInstanceRestoration){return $false}
        if(Read-LauncherPiaReconnect){return $false}
        foreach($package in $base.GamePackages){
            $app=$script:HybridApps[$package]
            if(-not $app -or ($app.NeedsFreshJoin -and -not $app.LinkSentUtc)){return $false}
        }
        $script:CurrentEmulatorInstance=$instance;$script:AppWindowSnapshotTicks=0
        foreach($package in $base.GamePackages){
            $Config=$base.Clone();$Config.GamePackage=$package;$Config.LauncherPackage=$package;$script:PoolActivePackage=$package
            $app=$script:HybridApps[$package]
            $state=Get-LauncherSessionState -RequireReady:([bool]$app.LinkSentUtc)
            Update-LauncherEarlyDisconnectState $package $state
            Assert-LauncherEarlyDisconnectRestoration
            if($state -cne 'InGame'){return $false}
        }
        foreach($package in $base.GamePackages){
            $Config=$base.Clone();$Config.GamePackage=$package;$Config.LauncherPackage=$package
            $app=$script:HybridApps[$package]
            $app.Ready=$true;$app.NeedsFreshJoin=$false;$app.LinkSentUtc=$null;$app.JoiningUtc=$null;$app.OpenRequestUtc=$null;$app.RecoveryCheckUtc=$null;$app.RecoveryPending=$false;$app.RecoveryCloseCompleted=$false;$app.RecoveryReason='';$app.LastState='InGame';$app.NegativeCount=0
            Reset-JoinedAppCrashCount -Package $package;Reset-FlowStageTimeout -Stage Game
        }
        $script:PoolPendingRecovery=$null;$script:PoolSetupReason=$null
        if($script:BootRequestRecord.Phase -in @('Waiting','SettingUp')){Set-BootRequestPhase Finished}
        Write-FlowStatus 'Both apps are already in game. Setup not needed; worker released.' -Key SetupHealthy -Emulator
        return $true
    }catch [System.Management.Automation.PipelineStoppedException]{throw}
    catch [OperationCanceledException]{throw}
    catch{return $false}
    finally{$Config=$base}
}
function Get-LauncherCloseTaskFunctionNames {param([switch]$Graceful) if($Graceful){return @('Assert-LauncherManagedPath','Assert-PoolSetupTurn','Clear-ProcessCheckCache','Close-AppsBeforeManualShutdown','Confirm-AdbTransportFailure','ConvertTo-LauncherConfigKey','ConvertTo-NativeArgument','Enter-EmulatorLoadingSlot','Enter-LauncherAdbInterval','Flush-ReplacementFile','Format-LauncherLogReason','Get-AdbTransportFailure','Get-AppAttemptFailureKey','Get-BootInventory','Get-InstanceInfo','Get-LauncherCloseProcessSnapshot','Get-LauncherConfigPath','Get-LauncherConfigRoot','Get-LauncherDefaultConfigValues','Get-LauncherRunPaths','Get-LauncherRuntimeSettings','Get-LauncherShutdownWorkerFunctionNames','Get-LauncherSupportedConfigValues','Get-LauncherUiRuntimeSettings','Get-LoadingLimitPolicy','Get-NoRootConfigPath','Get-NoRootRootMode','Get-UniversalAdbInterval','Initialize-LauncherAdbInterval','Invoke-Android','Invoke-LauncherBatchCloseRunningInstances','Invoke-LauncherCloseInstance','Invoke-LauncherCloseRunningInstances','Invoke-LauncherForceCloseProcesses','Invoke-Ld','Invoke-NoRootNative','New-LdCommandTimeoutError','Prepare-GameAppDataForOpening','Read-LauncherUiConfig','Register-AppAttemptFailure','Register-FlowStageTimeout','Register-GameAttemptFailure','Request-EmulatorLoadingSlot','Request-InstanceRestoration','Reset-AppCrashTracking','Set-BootRequestPhase','Set-EmulatorLiveObservation','Set-EmulatorRestoreRequired','Start-LauncherProcess','Sync-AppCrashBoot','Test-EmulatorResponsive','Test-FlowStopRequested','Test-LoadingActionPermission','Test-StatusCheckCommand','Update-LauncherConfigFormat','Wait-FlowPause','Wait-LoadingActionPermission','Wait-StatusCheckSlot','Write-FlowStatus','Write-ReplacementTextFile')};return @('Get-LauncherRunPaths','Invoke-LauncherForceCloseProcesses')}
function Invoke-LauncherBatchCloseRunningInstances {
    param([string]$Directory,[string]$StopFile='')
    $paths=Get-LauncherRunPaths $Directory;$mutex=[Threading.Mutex]::new($false,$paths.MutexName);$held=$false
    $failures=[Collections.Generic.List[string]]::new();$ids=@();$inventory=@{};$cancelled=$false;$forceCloseRan=$false;$forceStoppedCount=0
    try{
        try{$held=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$held=$true}
        if(-not $held){throw 'Automation is still running. Wait for Stop to finish before closing emulators.'}
        $Config=Get-LauncherRuntimeSettings (Get-LauncherConfigPath $Directory)
        $Config.CommandTimeout=10;$Config.StopFilePath=$StopFile;$InstanceIndex=-1;$script:PoolRole=$null
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Emulator close cancelled.')}
        try{$inventory=Get-BootInventory $Config;$ids=@($inventory.Values|Where-Object{$_.ProcessId -gt 0 -or $_.AndroidStarted}|ForEach-Object{[int]$_.Id})}
        catch [OperationCanceledException]{throw}
        catch{$failures.Add('Could not read the initial emulator list: '+$_.Exception.GetBaseException().Message)}
        Write-Host 'Closing all emulators through LDPlayer close-all. App closure is skipped.'
        try{$null=Invoke-Ld -Arguments @('quitall') -TimeoutSeconds 10}
        catch [OperationCanceledException]{throw}
        catch{$failures.Add('LDPlayer close-all: '+$_.Exception.GetBaseException().Message)}
        $deadline=[datetime]::UtcNow.AddSeconds(5)
        while(@(Get-LauncherCloseProcessSnapshot -EmulatorsOnly).Count -and [datetime]::UtcNow -lt $deadline){
            if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Emulator close cancelled.')}
            Start-Sleep -Milliseconds 200
        }
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Emulator close cancelled before final force close.')}
        Write-Host 'LDPlayer close-all finished. Force closing remaining LDPlayer and ADB processes...'
        $force=Invoke-LauncherForceCloseProcesses $Directory;$forceCloseRan=$true;$forceStoppedCount=[int]$force.StoppedCount;$remaining=@($force.Remaining)
        foreach($message in @($force.Errors)){if($message){$failures.Add([string]$message)}}
    }catch [OperationCanceledException]{$cancelled=$true;$remaining=@(Get-LauncherCloseProcessSnapshot)}
    finally{if($held){$mutex.ReleaseMutex()};$mutex.Dispose()}
    $remainingIds=@($remaining|ForEach-Object{[int]$_.Id})
    $stoppedCount=@(foreach($id in $ids){$row=$inventory[$id];if($row.ProcessId -notin $remainingIds -and $row.UiProcessId -notin $remainingIds -and $row.VmProcessId -notin $remainingIds){$id}}).Count
    return @{StoppedCount=$stoppedCount;Remaining=$remaining;Errors=$failures.ToArray();Cancelled=$cancelled;WorkerCount=0;ForceCloseRan=$forceCloseRan;ForceStoppedCount=$forceStoppedCount}
}
function Initialize-LauncherCloseEmulatorsControl {
    if($Ui.CloseEmulators){return}
    $button=New-Object LauncherDarkButton;$button.Text='Close emulators';$button.Size=[Drawing.Size]::new(126,30);$Ui.CloseEmulators=$button
    $button.Add_Click({try{Start-LauncherUiStopAndClose -WithoutApps}catch{Add-LauncherUiLog ($_.Exception.GetBaseException().Message+"`r`n")}})
    $tip=[Windows.Forms.ToolTip]::new();$tip.SetToolTip($button,'Close all emulators through LDPlayer without closing apps first, then force-close remaining LDPlayer and ADB processes.');$Ui.CloseEmulatorsTip=$tip
}
function Get-LauncherCloseProcessSnapshot {
    param([switch]$EmulatorsOnly)
    $names=if($EmulatorsOnly){@('dnplayer','ld9boxheadless')}else{@('dnplayer','ld9boxheadless','ld9BoxSVC','adb')}
    foreach($process in @(Get-Process -Name $names -ErrorAction SilentlyContinue)){
        $processId=0;$name=''
        try{
            $processId=[int]$process.Id;$name=[string]$process.ProcessName
            if($name -in $names -and -not $process.HasExited){@{Name=$name+'.exe';Id=$processId}}
        }catch{if($processId -gt 0 -and $name -in $names){@{Name=$name+'.exe';Id=$processId}}}
        finally{try{$process.Dispose()}catch{}}
    }
}
function Get-OfflineBackupPackageIssues {
    param($Disk,[string[]]$Packages)
    $required=@($Packages+@('com.privateinternetaccess.android')|Sort-Object -Unique)
    $reader=$null;$stream=$null
    try{
        $bytes=$Disk.TryRead('system/packages.xml')
        if($null -eq $bytes){return 'Installed-package list is missing; game apps and PIA VPN could not be verified.'}
        $options=[Xml.XmlReaderSettings]::new();$options.DtdProcessing=[Xml.DtdProcessing]::Prohibit;$options.XmlResolver=$null;$options.MaxCharactersInDocument=16777216
        $stream=[IO.MemoryStream]::new($bytes,$false);$reader=[Xml.XmlReader]::Create($stream,$options)
        $registry=[Xml.XmlDocument]::new();$registry.XmlResolver=$null;$registry.Load($reader)
        if($registry.DocumentElement.Name -cne 'packages'){throw 'Invalid installed-package list.'}
        $registered=@{};foreach($node in $registry.DocumentElement.SelectNodes('package')){$registered[$node.GetAttribute('name')]=$true}
        $reader.Dispose();$reader=$null;$stream.Dispose();$stream=$null
        $uninstalled=@{};$bytes=$Disk.TryRead('system/users/0/package-restrictions.xml')
        if($null -ne $bytes){
            $stream=[IO.MemoryStream]::new($bytes,$false);$reader=[Xml.XmlReader]::Create($stream,$options)
            $restrictions=[Xml.XmlDocument]::new();$restrictions.XmlResolver=$null;$restrictions.Load($reader)
            if($restrictions.DocumentElement.Name -cne 'package-restrictions'){throw 'Invalid per-user package list.'}
            foreach($node in $restrictions.DocumentElement.SelectNodes('pkg')){if($node.GetAttribute('installed') -ceq 'false'){$uninstalled[$node.GetAttribute('name')]=$true}}
        }
        foreach($package in $required){
            if(-not $registered.ContainsKey($package) -or $uninstalled.ContainsKey($package)){
                $label=if($package -ceq 'com.privateinternetaccess.android'){'PIA VPN (com.privateinternetaccess.android)'}else{$package}
                "$label : package missing."
            }
        }
    }catch{return 'Installed-package list is unreadable; game apps and PIA VPN could not be verified.'}
    finally{if($reader){$reader.Dispose()};if($stream){$stream.Dispose()}}
}

function Assert-LauncherStartupConnections {
    param($Settings,[int]$Group=0)
    $missing=[Collections.Generic.List[string]]::new()
    if($Group -gt 0 -and -not $Settings.LauncherVpnOnly){
        if([string]::IsNullOrWhiteSpace([string]$Settings.GroupServerLink)){$missing.Add('Group server link')}
    }elseif(Test-LauncherPlaceIdJoin $Settings $Group){
        $null=Get-LauncherPlaceIdLink $Settings
    }else{
        $links=@($Settings.ServerLinks|Where-Object{-not [string]::IsNullOrWhiteSpace([string]$_)})
        if(-not $links.Count -and [string]::IsNullOrWhiteSpace([string]$Settings.ServerLink)){$missing.Add('Server links')}
    }
    if([string]::IsNullOrWhiteSpace([string]$Settings.RobloxEndpointProxy)){$missing.Add('Roblox endpoint proxy')}
    if($missing.Count){throw ('Cannot start. Fill in: '+($missing -join ', ')+'.')}
}

function Get-LauncherSupportedConfigValues {
    $values=@{
        ExcludedLdPlayerIds = ''; LdPlayerInstallPath = 'C:\LDPlayer\LDPlayer9'; LdConsolePath = ''; LogSnapshotLdPlayerId = ''
        GamePackages = ''; GamePackage = 'local.deltalite.a'; LauncherPackage = ''; ServerLink = ''; EmulatorsPerServerLink = '5'
        LdPlayerOpenTimeout = '120'; LauncherOpenTimeout = '60'; GameJoinTimeout = '120'; GameHomeTimeout = '60'; AppStateRecoveryTimeout = '30'; GameReadyLogMarker = ''
        UniversalAdbInterval = '2'; CommandTimeout = '30'; PollInterval = '1'; MinCheckDelay = '1'; RetryDelay = '2'
        InstanceLaunchDelay = '5'; InstanceRelaunchDelay = '10'
        MaxLoadingInstances = '5'; InstancesPerRow = '10'; LoadingInstanceThreshold = '10'; MaxLoadingInstancesAboveThreshold = '3'
        MaxLoadingApps = '2'
        AutoRestartHours = '0'; SkipRepairNextStart = '0'
        InstanceOpenTimeoutLimit = '2'; GameOpenTimeoutLimit = '2'; AppCrashLimit = '2'; AppAttemptFailureLimit = '3'; EarlyDisconnectWindowSeconds = '300'; EarlyDisconnectFailureLimit = '1'
        PackageCheckFailuresBeforeRestart = '2'; PackageCheckRecoveryCyclesBeforeRestore = '2'; PackageCheckRetryDelay = '10'
        MaxRestoringInstances = '1'; RestoreBackupFile = ''; RecoveryMode = 'Backup'; RecoveryTemplateId = '0'; ResetInstanceCount = '15'
        MaxInstanceLaunchAttempts = '3'; LauncherRelaunchDelay = '3'; MaxServerLinkAttempts = '0'
        MonitorGame = '1'; GameCheckInterval = '5'; RobloxEndpointInterval = '10'; RobloxEndpointProxy = ''
        }
    $defaults=Get-LauncherDefaultConfigValues
    foreach($key in $defaults.Keys){$values[$key]=$defaults[$key]}
    return $values
}

function Update-LauncherConfigFormat {
    param([string]$Path)
    if(-not [IO.File]::Exists($Path)){return}
    $Path=[IO.Path]::GetFullPath($Path)
    $hash=[Security.Cryptography.SHA256]::Create()
    try{$digest=[BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($Path.ToLowerInvariant()))).Replace('-','')}finally{$hash.Dispose()}
    $mutex=[Threading.Mutex]::new($false,('Local\LauncherConfigUpgrade-'+$digest.Substring(0,24)));$held=$false
    try{
        try{$held=$mutex.WaitOne(10000)}catch [Threading.AbandonedMutexException]{$held=$true}
        if(-not $held){throw 'Config update is busy. Try again after the current settings operation finishes.'}
        $original=[IO.File]::ReadAllText($Path)
        $defaults=Get-LauncherDefaultConfigValues;$supported=Get-LauncherSupportedConfigValues
        $entries=[Collections.Generic.List[object]]::new()
        $trimmed=$original.Trim()
        if($trimmed.StartsWith('{')){
            try{
                $json=ConvertFrom-Json $trimmed -ErrorAction Stop
                foreach($property in $json.PSObject.Properties){
                    if($property.Name -ieq 'ServerLinks' -and $property.Value -is [array]){
                        $index=0;foreach($link in $property.Value){$index++;$entries.Add(@{Name="ServerLink.$index";Value=[string]$link})};continue
                    }
                    $value=if($property.Value -is [array]){$property.Value -join ','}elseif($null -eq $property.Value){''}else{[string]$property.Value}
                    $entries.Add(@{Name=$property.Name;Value=$value})
                }
            }catch{$entries.Clear()}
        }
        if(-not $entries.Count){
            foreach($line in ($original -split '\r?\n')){
                if($line -match '^\s*([A-Za-z][A-Za-z0-9_.]*)\s*[=:]\s*(.*?)\s*$'){
                    $value=$Matches[2];$name=$Matches[1]
                    if($value.Length -ge 2 -and (($value[0] -eq '"' -and $value[$value.Length-1] -eq '"') -or ($value[0] -eq "'" -and $value[$value.Length-1] -eq "'"))){$value=$value.Substring(1,$value.Length-2)}
                    $entries.Add(@{Name=$name;Value=$value})
                }
            }
        }
        $values=@{};$priority=@{};$explicit=@{}
        foreach($entry in $entries){
            $raw=[string]$entry.Name;$name=ConvertTo-LauncherConfigKey $raw
            if($name -match '^ServerLink\.([1-9][0-9]*)$'){
                $number=0;if(-not [int]::TryParse($Matches[1],[ref]$number)){continue};$name="ServerLink.$number"
            }elseif(-not $supported.ContainsKey($name)){continue}
            $rank=if($raw -ieq $name){2}else{1}
            if($priority.ContainsKey($name) -and $priority[$name] -gt $rank){continue}
            $value=[string]$entry.Value
            if($value -match '[\r\n]'){continue}
            if($name -in @('EnableVpnCheck','MonitorGame','SkipRepairNextStart')){
                if($value -ieq 'true'){$value='1'}elseif($value -ieq 'false'){$value='0'}
            }
            $values[$name]=$value;$priority[$name]=$rank;$explicit[$name]=$true
        }
        if(-not $explicit.ContainsKey('GamePackages')){
            if($explicit.ContainsKey('GamePackage')){$values.GamePackages=$values.GamePackage}
            elseif($explicit.ContainsKey('LauncherPackage')){$values.GamePackages=$values.LauncherPackage}
        }
        if(-not $explicit.ContainsKey('LdPlayerInstallPath') -and $explicit.ContainsKey('LdConsolePath') -and $values.LdConsolePath){$values.LdPlayerInstallPath=[IO.Path]::GetDirectoryName($values.LdConsolePath.Trim('"'))}
        foreach($key in $defaults.Keys){if(-not $values.ContainsKey($key)){$values[$key]=[string]$defaults[$key]}}
        if($values.ContainsKey('UniversalAdbInterval')){
            $values.PollInterval=$values.UniversalAdbInterval;$values.MinCheckDelay=$values.UniversalAdbInterval
        }
        $numbered=@($values.Keys|Where-Object{$_ -match '^ServerLink\.[1-9][0-9]*$'}|Sort-Object {[int]($_ -split '\.')[1]})
        if($numbered.Count){$values.Remove('ServerLink')}
        $keys=@('ExcludedLdPlayerIds','EnableVpnCheck')+@($values.Keys|Where-Object{$_ -notin @('ExcludedLdPlayerIds','EnableVpnCheck') -and $_ -notmatch '^ServerLink\.[1-9][0-9]*$'}|Sort-Object)+$numbered
        $lines=@(foreach($key in $keys){if($values.ContainsKey($key)){$key+'='+[string]$values[$key]}})
        $updated=($lines -join "`r`n")+"`r`n"
        if($updated -ceq $original){return}
        $temporary=$Path+'.upgrade-'+[guid]::NewGuid().ToString('N')+'.tmp'
        try{
            [IO.File]::WriteAllText($temporary,$updated,[Text.UTF8Encoding]::new($false))
            if([IO.File]::ReadAllText($Path) -cne $original){throw 'Config changed during its upgrade. Retry to preserve the latest values.'}
            [IO.File]::Replace($temporary,$Path,($Path+'.previous'))
        }finally{if([IO.File]::Exists($temporary)){[IO.File]::Delete($temporary)}}
        Write-Host 'Config updated; existing values kept.'
    }finally{if($held){$mutex.ReleaseMutex()};$mutex.Dispose()}
}

function Get-LauncherWindowListing {
    param($Settings)
    return (Get-LauncherBatchNativeListing $Settings)
}
function Save-LauncherWindowColumns {
    if($Ui.LoadingWindowColumns -or -not $Ui.InstancesPerRow -or -not $Ui.ConfigPath -or -not [IO.File]::Exists($Ui.ConfigPath)){return}
    try{Set-LauncherConfigValues $Ui.ConfigPath @{InstancesPerRow=[string][int]$Ui.InstancesPerRow.Value} -Automatic}
    catch{Add-LauncherUiLog ('Could not save windows per row: '+$_.Exception.GetBaseException().Message+"`r`n")}
}
function Read-LauncherLiveWindowColumns {
    param($Settings,$State)
    $now=[datetime]::UtcNow
    if($State.NextColumnCheck -and $now -lt $State.NextColumnCheck){return $false}
    $State.NextColumnCheck=$now.AddSeconds(3)
    $columns=10;if($Settings.InstancesPerRow){$columns=[int]$Settings.InstancesPerRow}
    if($Settings.ConfigFilePath -and [IO.File]::Exists($Settings.ConfigFilePath)){
        try{
            foreach($line in [IO.File]::ReadAllLines($Settings.ConfigFilePath)){
                if($line -match '^\s*InstancesPerRow\s*=\s*(\d+)\s*$'){$candidate=0;if([int]::TryParse($Matches[1],[ref]$candidate) -and $candidate -ge 1 -and $candidate -le 50){$columns=$candidate}}
            }
        }catch{return $false}
    }
    $changed=($columns -ne [int]$Settings.InstancesPerRow)
    $Settings.InstancesPerRow=$columns
    return $changed
}
function Initialize-LauncherArrangeControl {
    if(-not $Ui.Arrange -or $Ui.ArrangeBox){return}
    $box=[Windows.Forms.Panel]::new();$box.Size=[Drawing.Size]::new(196,32);$box.BorderStyle='FixedSingle';$box.AccessibleName='Arrange windows and instances per row'
    $number=[Windows.Forms.NumericUpDown]::new();$number.Minimum=1;$number.Maximum=50;$number.Value=10;$number.Dock='Right';$number.Width=58;$number.AccessibleName='Instances per row';$number.Margin=[Windows.Forms.Padding]::new(0)
    $Ui.Arrange.Dock='Fill';$Ui.Arrange.Margin=[Windows.Forms.Padding]::new(0)
    $box.Controls.Add($Ui.Arrange);$box.Controls.Add($number);$Ui.ArrangeBox=$box;$Ui.InstancesPerRow=$number
    $tip=[Windows.Forms.ToolTip]::new();$tip.AutoPopDelay=15000;$tip.SetToolTip($number,'Windows per row. Changes are saved and applied while the launcher is running.');$Ui.ArrangeTip=$tip
    $number.Add_ValueChanged({Save-LauncherWindowColumns})
    if($Ui.ArrangeStatus){$Ui.ArrangeStatus.Add_MouseEnter({if($Ui.ArrangeTip){$Ui.ArrangeTip.SetToolTip($Ui.ArrangeStatus,[string]$Ui.ArrangeStatus.Text)}})}
}
function Invoke-LauncherWindowArrangement {
    param($Settings)
    $Config=$Settings
    for($attempt=1;$attempt -le 3;$attempt++){
        try{
            $count=Update-EmulatorWindowLayout $Settings @{} -Force
            if($count -gt 0 -or $attempt -eq 3){return [int]$count}
        }catch{if($_.Exception.Data['LayoutCannotFit'] -or $attempt -eq 3){throw}}
        Start-Sleep -Milliseconds 500
    }
}
function New-LauncherResetDialog {
    param([int]$Count=15)
    $dialog=[Windows.Forms.Form]::new();$dialog.Text='Reset emulators';$dialog.StartPosition='CenterParent';$dialog.FormBorderStyle='FixedDialog'
    $dialog.ClientSize=[Drawing.Size]::new(580,390);$dialog.MaximizeBox=$false;$dialog.MinimizeBox=$false;$dialog.ShowInTaskbar=$false;$dialog.Font=[Drawing.Font]::new('Segoe UI',10)
    $layout=[Windows.Forms.TableLayoutPanel]::new();$layout.Dock='Fill';$layout.Padding=[Windows.Forms.Padding]::new(18);$layout.ColumnCount=1;$layout.RowCount=5
    foreach($height in @(34,44,38,175,44)){$null=$layout.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::Absolute,$height))}
    $dialog.Controls.Add($layout)
    $title=[Windows.Forms.Label]::new();$title.Text='Create copies from LDPlayer 0';$title.Font=[Drawing.Font]::new('Segoe UI',12,[Drawing.FontStyle]::Bold);$title.AutoSize=$true;$layout.Controls.Add($title,0,0)
    $row=[Windows.Forms.FlowLayoutPanel]::new();$row.Dock='Fill';$row.WrapContents=$false
    $label=[Windows.Forms.Label]::new();$label.Text='New emulators (excluding template 0)';$label.AutoSize=$true;$label.Margin=[Windows.Forms.Padding]::new(0,8,12,0);$row.Controls.Add($label)
    $input=[Windows.Forms.NumericUpDown]::new();$input.Minimum=0;$input.Maximum=1000;$input.Value=[math]::Max(0,[math]::Min(1000,$Count));$input.Width=86;$input.Margin=[Windows.Forms.Padding]::new(0,4,0,0);$row.Controls.Add($input);$layout.Controls.Add($row,0,1)
    $summary=[Windows.Forms.Label]::new();$summary.AutoSize=$true;$summary.Dock='Fill';$layout.Controls.Add($summary,0,2)
    $input.Add_ValueChanged({param($sender,$event)$sender.Tag.Text=('Create '+[int]$sender.Value+' new emulators; '+(1+[int]$sender.Value)+' total including LDPlayer 0.')})
    $input.Tag=$summary;$summary.Text=('Create '+[int]$input.Value+' new emulators; '+(1+[int]$input.Value)+' total including LDPlayer 0.')
    $warning=[Windows.Forms.Label]::new();$warning.Dock='Fill';$warning.Text="Only LDPlayer 0 may exist. It will be kept and closed before copying; no existing emulator is deleted.`r`n`r`nReset clears saved backups, app data, account metadata, excluded IDs, the PIA group cache and all recovery/loading queues.`r`n`r`nNew copies use native new-instance and direct template-file copying."
    $warning.MaximumSize=[Drawing.Size]::new(540,0);$layout.Controls.Add($warning,0,3)
    $buttons=[Windows.Forms.FlowLayoutPanel]::new();$buttons.Dock='Fill';$buttons.FlowDirection='RightToLeft'
    $cancel=[Windows.Forms.Button]::new();$cancel.Text='Cancel';$cancel.Size=[Drawing.Size]::new(95,32);$cancel.DialogResult=[Windows.Forms.DialogResult]::Cancel;$buttons.Controls.Add($cancel)
    $confirm=[Windows.Forms.Button]::new();$confirm.Text='Reset emulators';$confirm.Size=[Drawing.Size]::new(145,32);$confirm.DialogResult=[Windows.Forms.DialogResult]::OK;$buttons.Controls.Add($confirm);$layout.Controls.Add($buttons,0,4)
    $dialog.CancelButton=$cancel;$dialog.Tag=@{Count=$input;Summary=$summary;Warning=$warning;Confirm=$confirm;Cancel=$cancel}
    Set-LauncherUiDarkTheme $dialog
    return $dialog
}
function Show-LauncherResetDialog {
    param([int]$Count=15)
    $dialog=New-LauncherResetDialog $Count
    try{if($dialog.ShowDialog($Ui.Form) -eq [Windows.Forms.DialogResult]::OK){return [int]$dialog.Tag.Count.Value};return $null}finally{$dialog.Dispose()}
}
function New-LauncherLaunchModeControl {
    param($Panel)
    $control=[Windows.Forms.ComboBox]::new();$control.DropDownStyle='DropDownList';$control.Size=[Drawing.Size]::new(150,30)
    $control.Margin=[Windows.Forms.Padding]::new(0,4,6,4);$control.AccessibleName='Launch mode'
    $control.Items.AddRange([object[]]@('Games + VPN','VPN only (all)'));$control.SelectedIndex=0;$Panel.Controls.Add($control)
    $control.Add_SelectedIndexChanged({
        if(Test-LauncherUiVpnOnly){$Ui.ServerGroup.SelectedIndex=0}
        if($Ui.ServerGroup){$Ui.ServerGroup.Enabled=(-not (Test-LauncherUiVpnOnly) -and -not (Test-LauncherRunning $Ui.Directory))}
        Save-LauncherLaunchChoices
    })
    return $control
}
function Invoke-LauncherVpnOnlyFlow {
    if($script:PoolRole -eq 'Monitor'){
        try{$instance=Get-NoRootInstance}
        catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch [OperationCanceledException]{
            if((Test-FlowStopRequested) -or $_.Exception.Data['PoolNeedsSetup'] -or $_.Exception.Data['PoolWorkerRetired']){throw}
            Write-FlowStatus 'Emulator list unavailable. No closed instance was assumed.' -Key VpnOnlyInventory -Emulator;return 'Monitoring'
        }
        catch{Write-FlowStatus 'Emulator list unavailable. No closed instance was assumed.' -Key VpnOnlyInventory -Emulator;return 'Monitoring'}
        if(-not $instance -or $instance.ProcessId -le 0){
            $script:VpnVerifiedBoot=0;$script:PiaAssumedBoot=0;$script:NoRootReadyBoot=0;$script:PiaReaderBoot=0
            Set-EmulatorLiveObservation -EmulatorState Offline -ResetApps
            Assert-PoolSetupTurn
        }
        if(-not $instance.AndroidStarted -or $script:NoRootReadyBoot -ne $instance.ProcessId){Assert-PoolSetupTurn}
        Set-EmulatorLiveObservation -EmulatorState VpnReady -ResetApps
        return 'Monitoring'
    }
    Assert-PoolSetupTurn
    Start-SelectedEmulator
    $instance=Get-NoRootInstance;$script:NoRootReadyBoot=$instance.ProcessId;$script:CurrentEmulatorInstance=$instance
    Ensure-SessionVpn
    Set-EmulatorLiveObservation -EmulatorState VpnReady -ResetApps
    if($script:BootRequestRecord -and $script:BootRequestRecord.Phase -ne 'Finished'){Set-BootRequestPhase Finished}
    Write-FlowStatus 'VPN ready. Setup slot released; watching only for a closed emulator.' -Key VpnOnlyReady -Emulator
    return 'Monitoring'
}
function Restore-LauncherEmulatorGroupChoice {
    if($null -eq $Ui.PendingEmulatorGroup -or -not $Ui.ServerGroup -or (Test-LauncherUiVpnOnly)){return}
    if([int]$Ui.PendingEmulatorGroup -ge $Ui.ServerGroup.Items.Count){return}
    $Ui.RestoringLaunchChoices=$true
    try{$Ui.ServerGroup.SelectedIndex=[int]$Ui.PendingEmulatorGroup;$Ui.PendingEmulatorGroup=$null}finally{$Ui.RestoringLaunchChoices=$false}
}
function Set-LauncherWorkerLaunchChoices {
    param($Info,$Settings)
    $Info.EnvironmentVariables['LAUNCHER_CONFIG_PATH']=[IO.Path]::GetFullPath($Settings.ConfigFilePath)
    $Info.EnvironmentVariables['LAUNCHER_PIA_SERVER_GROUP']=[string]$Settings.PiaServerGroup
}
function Apply-LauncherWorkerLaunchChoices {
    param($Settings)
    if($env:LAUNCHER_FLOW_MODE -ne 'worker'){return}
    if($null -ne $env:LAUNCHER_PIA_SERVER_GROUP){
        $Settings.PiaServerGroup=ConvertTo-LauncherPiaPoolSelection ([string]$env:LAUNCHER_PIA_SERVER_GROUP)
    }
}
function Restore-LauncherLaunchChoices {
    if(-not $Ui.LaunchMode -or -not $Ui.ServerGroup){return}
    $values=Read-LauncherUiConfig $Ui.ConfigPath;$Ui.RestoringLaunchChoices=$true
    try{
        $group=0;$null=[int]::TryParse([string]$values.SelectedEmulatorGroup,[ref]$group)
        $Ui.PendingEmulatorGroup=[math]::Max(0,$group)
        $Ui.LaunchMode.SelectedIndex=if($values.LaunchMode -ieq 'VpnOnly'){1}else{0}
        if(Test-LauncherUiVpnOnly){$Ui.ServerGroup.SelectedIndex=0;$Ui.PendingEmulatorGroup=0}
        elseif($Ui.PendingEmulatorGroup -lt $Ui.ServerGroup.Items.Count){$Ui.ServerGroup.SelectedIndex=$Ui.PendingEmulatorGroup;$Ui.PendingEmulatorGroup=$null}
    }finally{$Ui.RestoringLaunchChoices=$false}
}
function Assert-LauncherVpnOnlyInstanceRestorationSafe {
    param($Settings=$Config,[int]$Id=$InstanceIndex,$Entry=$null)
    if(-not $Settings.LauncherVpnOnly){return}
    if(-not $Entry){$Entry=Read-PendingInstanceRestoration $Settings $Id -IncludeDeferred}
    if(-not $Entry){return}
    if($Entry.Phase -eq 'Installing' -or $Entry.StagePath -or $Entry.AttemptToken){throw "Finish recovery for LDPlayer $Id in Games + VPN before using VPN-only mode; its disk transaction may be incomplete."}
    $root=Join-Path $Settings.LdPlayerInstallPath "vms/leidian$Id"
    foreach($path in @((Join-Path $root 'data.vmdk'),(Join-Path $root 'sdcard.vmdk'),(Join-Path $root 'leidian.vbox'),(Join-Path $Settings.LdPlayerInstallPath "vms/config/leidian$Id.config"))){if(-not [IO.File]::Exists($path)){throw "Finish recovery for LDPlayer $Id in Games + VPN before using VPN-only mode; live emulator files are missing."}}
}
function Test-LauncherUiVpnOnly {
    return ($Ui.LaunchMode -and $Ui.LaunchMode.SelectedIndex -eq 1)
}
function Save-LauncherLaunchChoices {
    if($Ui.RestoringLaunchChoices -or -not $Ui.ConfigPath -or (Test-LauncherRunning $Ui.Directory)){return}
    $values=@{}
    if($Ui.ServerGroup){$values.SelectedEmulatorGroup=[string][math]::Max(0,$Ui.ServerGroup.SelectedIndex)}
    if($Ui.LaunchMode){$values.LaunchMode=if(Test-LauncherUiVpnOnly){'VpnOnly'}else{'GamesAndVpn'}}
    if($Ui.PiaGroup -and -not $Ui.PiaGroupsUnavailable){$values.PiaServerGroup=[string]$Ui.PiaSelectedCountry}
    try{Set-LauncherConfigValues $Ui.ConfigPath $values}catch{Add-LauncherUiLog ('Launch choices could not be saved: '+$_.Exception.Message+"`r`n")}
}
function Get-LauncherPiaReader {return @{Base64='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';Sha256='7647B21C1F64382E72AA446DED38737FFC894BF6A39AA6398C91ACD5FABC551E'}}
function Get-LauncherPiaCaptureHost {return @{Base64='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';Sha256='897416B9814904BE24C243257DF1A6F36B09EA3CF59E691DB08B7410E823CE32';Extension='exe'}}
function Test-LauncherPiaLocation {
    param($Screen,[string]$Location)
    if($Location -and -not (Test-LauncherPiaText $Screen $Location)){
        $locationFound=$false
        foreach($node in @(Get-LauncherPiaNodes $Screen)){
            if($node.GetAttribute('content-desc').Trim() -cmatch ('(?:^|:\s*)'+[regex]::Escape($Location)+'\s*$')){$locationFound=$true;break}
        }
        if(-not $locationFound){return $false}
    }
    return $true
}
function New-LauncherPiaConnectionTimeout {
    param($Location,[Exception]$Cause)
    $failure=[TimeoutException]::new(('PIA connection timed out at '+$Location.Name+'.'),$Cause)
    $failure.Data['PiaConnectionTimeout']=$true;$failure.Data['PiaLocationId']=[string]$Location.Id
    return $failure
}
function Arrange-LauncherCompactToolbar {
    Initialize-LauncherArrangeControl
    Initialize-LauncherCloseEmulatorsControl
    Initialize-LauncherAccountFormControl
    Initialize-LauncherPiaCaptureToggle
    Initialize-LauncherRenewalControl
    $toolbar=$Ui.Toolbar
    if(-not $toolbar){return}

    $toolbar.SuspendLayout();$toolbar.Controls.Clear();$toolbar.FlowDirection='TopDown';$toolbar.WrapContents=$false;$toolbar.Padding=[Windows.Forms.Padding]::new(0)
    $rows=@()
    foreach($name in @('Run','Tools','Recovery')){
        $row=[Windows.Forms.FlowLayoutPanel]::new();$row.Name=$name;$row.AutoSize=$true;$row.WrapContents=$true;$row.Margin=[Windows.Forms.Padding]::new(0)
        $toolbar.Controls.Add($row);$rows+=,$row
    }
    $plan=@(
        @{Row=0;Name='Start';Width=72},@{Row=0;Name='Stop';Width=64},@{Row=0;Name='ServerGroup';Width=135},@{Row=0;Name='PiaGroupBox';Width=258},@{Row=0;Name='LaunchMode';Width=136},@{Row=0;Name='PiaCaptureCurrent';Width=220},
        @{Row=1;Name='Save';Width=110},@{Row=1;Name='Reload';Width=75},@{Row=1;Name='ArrangeBox';Width=196},@{Row=1;Name='AccountForm';Width=195},@{Row=1;Name='ExportData';Width=120},@{Row=1;Name='ImportData';Width=120},
        @{Row=2;Name='Reset';Width=134},@{Row=2;Name='Renew';Width=165},@{Row=2;Name='StopClose';Width=178},@{Row=2;Name='CloseEmulators';Width=126},@{Row=2;Name='ForceClose';Width=158}
    )
    foreach($item in $plan){
        $control=$Ui[$item.Name];if(-not $control){continue}
        $control.Anchor='Top,Left';$control.Dock='None';$control.Margin=[Windows.Forms.Padding]::new(0,4,6,4)
        $control.Size=[Drawing.Size]::new($item.Width,30);$rows[$item.Row].Controls.Add($control)
    }
    $Ui.ToolbarRows=$rows
    if($Ui.ArrangeStatus){$Ui.ArrangeStatus.Top=4}
    $toolbar.ResumeLayout($true);Update-LauncherUiToolbarHeight
}
function ConvertTo-LauncherPiaPoolSelection {
    param([string]$Value)
    $keys=@(foreach($part in ($Value -split ',')){
        $key=$part.Trim().ToUpperInvariant()
        if(-not $key){continue}
        if($key -notmatch '^(?:[A-Z]{2}|SINGLE|ALL)$'){throw 'PIA pool must be ALL or contain country codes and SINGLE, separated by commas.'}
        $key
    })
    if($keys -contains 'ALL'){return 'ALL'}
    return (($keys|Sort-Object -Unique) -join ',')
}
function Get-LauncherPiaColor {
    param($Screen)
    if($Screen.DocumentElement.GetAttribute('foreground') -cne 'com.privateinternetaccess.android'){return 'Unknown'}
    $color=$Screen.DocumentElement.GetAttribute('vpn-color')
    if($color -cin @('Green','Yellow','Red')){return $color}
    return 'Unknown'
}
function Get-LauncherPiaPowerState {
    param($Screen)
    switch(Get-LauncherPiaColor $Screen){'Green'{return 'Active'};'Yellow'{return 'Active'};'Red'{return 'Off'};default{return 'Unknown'}}
}

function Get-LauncherPiaCandidate {
    $null=Get-LauncherPiaAvailableLocations $Config
    $saved=Read-LauncherPiaAssignment
    if($saved){
        $catalog=if($Config.PiaAllLocations){$Config.PiaAllLocations}else{$Config.PiaLocations}
        $location=@($catalog|Where-Object{$_.Id -ceq $saved.LocationId -and $_.Country -ceq $saved.Country})|Select-Object -First 1
        if(-not $location){throw "Saved PIA location '$($saved.LocationName)' is missing from the country cache. Refresh PIA locations; its assignment was kept."}
        $script:PiaSelectedLocationId=[string]$location.Id
        return $location
    }
    $location=Get-LauncherUnassignedPiaCandidate
    $script:PiaSelectedLocationId=[string]$location.Id
    return $location
}
function Get-LauncherPiaScreenshotColor {
    param([datetime]$Deadline=[datetime]::MaxValue)
    Assert-PoolSetupTurn
    $captureStage='emulator window lookup';$entry=$null;$systemChecked=$false
    try{
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before the PIA window capture.')}
        $seconds=[int]$Config.CommandTimeout
        if($Deadline -lt [datetime]::MaxValue){$seconds=[math]::Min($seconds,[math]::Ceiling(($Deadline-(Get-LauncherVpnTime)).TotalSeconds))}
        if($seconds -le 0){throw [TimeoutException]::new('PIA window capture reached its deadline.')}
        $captureStage='emulator window lookup'
        $listing=Invoke-NoRootNative @('list2') $seconds
        if(-not $listing.Success){throw [IO.IOException]::new('Emulator window information is unavailable.')}
        $entry=@(Get-EmulatorWindowInventory $listing.Output @([int]$InstanceIndex))|Select-Object -First 1
        if(-not $entry -or $entry.Renderer -le 0 -or ($script:AppDataBootIdentity -gt 0 -and $entry.ProcessId -ne $script:AppDataBootIdentity)){throw [IO.IOException]::new('PIA emulator window identity changed.')}
        if($Deadline -lt [datetime]::MaxValue){$seconds=[math]::Min($seconds,[math]::Ceiling(($Deadline-(Get-LauncherVpnTime)).TotalSeconds))}
        if($seconds -le 0){throw [TimeoutException]::new('PIA window capture reached its deadline.')}
        $captureStage='Windows renderer capture'
        $color=Invoke-LauncherPiaWindowCapture $entry ([math]::Min(5000,$seconds*1000))
        $systemChecked=$true
        Assert-LauncherPiaAndroidSystem -ExpectedBoot $entry.ProcessId -Force:([bool](-not $color.Visible -or $color.Color -ceq 'Unknown'))
        if($color.Visible){$script:PiaScreenshotSize=@{Boot=$script:AppDataBootIdentity;Width=$color.Width;Height=$color.Height}}
        return $color
    }catch [OperationCanceledException]{throw}
    catch{
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped during the PIA window capture.')}
        if(-not $systemChecked -and $entry -and $captureStage -ceq 'Windows renderer capture'){Assert-LauncherPiaAndroidSystem -ExpectedBoot $entry.ProcessId -Force}
        $failure=[TimeoutException]::new(('PIA '+$captureStage+': '+$_.Exception.GetBaseException().Message))
        $failure.Data['PiaScreenshotUnavailable']=$true;$failure.Data['PiaCaptureStage']=$captureStage;throw $failure
    }
}
function Get-LauncherPiaPendingProtected {
    $pending=$script:PiaPendingProtected
    if(-not $pending -or $pending.Boot -ne $script:AppDataBootIdentity -or $pending.Group -cne $Config.PiaServerGroup){return $null}
    try{
        $screen=Get-LauncherPiaVisualUi ((Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout))
        if(Test-LauncherPiaProtected $screen $pending.Location){return [string]$pending.Location}
    }catch [System.Management.Automation.PipelineStoppedException]{throw}
    catch [OperationCanceledException]{throw}
    catch [TimeoutException]{}
    return $null
}
function Invoke-LauncherPiaRecovery {
    param([switch]$GameCheck,[switch]$ScreenshotCheck)
    Assert-PoolSetupTurn
    $instance=Get-NoRootInstance
    if($instance -and $script:PiaRecoveryBoot -gt 0 -and $instance.ProcessId -gt 0 -and $instance.ProcessId -ne $script:PiaRecoveryBoot){$script:PiaRecoveryPending=$false;return}
    $probe=Invoke-NoRootNative @('adb','--index',"$InstanceIndex",'--command','shell echo LAUNCHER_PIA_ANDROID_READY') 3
    if($probe.Success -and $probe.Output -ceq 'LAUNCHER_PIA_ANDROID_READY'){
        if($GameCheck){Write-FlowStatus 'Game-app check unavailable; Android responds. Retrying without reopening PIA.' -Key PiaGameCheck -Emulator;return}
        if($ScreenshotCheck){Write-FlowStatus 'PIA screenshot is unavailable; Android responds. Retrying without counting a VPN failure or replacing disks.' -Key PiaCapture -Emulator;return}
        Write-FlowStatus 'Android is responding. Retrying PIA.' -Key PiaRecovery -Emulator
        $script:PiaRecoveryPending=$false;$script:PiaCaptureRetryBoot=0
    }else{
        Write-FlowStatus 'Android is not responding. Restarting this emulator before retrying PIA.' -Key PiaRecovery -Emulator
        Close-NoRootManagedInstance
        Invoke-SpacedEmulatorLaunch -Relaunch
        $script:PiaRecoveryPending=$false;$script:PiaReaderBoot=0;$script:VpnVerifiedBoot=0;$script:NoRootReadyBoot=0;$script:NoRootAdbCheckedBoot=0;$script:RequiredAppsCheckedKey=$null
        $signal=[OperationCanceledException]::new('PIA recovery restarted the emulator. Normal setup will continue on its next turn.');$signal.Data['PoolNeedsSetup']=$true;throw $signal
    }
}

function Test-LauncherPiaReady {
    param($Screen)
    return (Get-LauncherPiaColor $Screen) -cin @('Green','Yellow','Red')
}

function Get-LauncherPiaLocationClaimPath {
    param($Settings=$Config)
    return (Join-Path (Get-LauncherConfigRoot $Settings.ConfigFilePath) 'restore\pia-location-claims.json')
}
function Get-LauncherPiaVisualUi {
    param([datetime]$Deadline=[datetime]::MaxValue)
    $color=Get-LauncherPiaScreenshotColor $Deadline
    [xml]$ui='<hierarchy foreground="" vpn-color="Unknown"></hierarchy>'
    if($color.Visible){
        $ui.DocumentElement.SetAttribute('foreground','com.privateinternetaccess.android')
        $ui.DocumentElement.SetAttribute('vpn-color',[string]$color.Color)
    }
    $ui.DocumentElement.SetAttribute('vpn-color-detail',[string]$color.Detail)
    return $ui
}
function New-LauncherPiaColorUnavailable {
    param([string]$Stage,[string]$Detail)
    $message='PIA color check unavailable: '+$Stage+'.'
    if($Detail){$message+=' Last capture: '+$Detail}
    $failure=[TimeoutException]::new($message)
    $failure.Data['PiaScreenshotUnavailable']=$true
    $failure.Data['PiaCaptureStage']='Windows renderer capture'
    return $failure
}
function Wait-LauncherPiaProtected {
    param([string]$Location,[datetime]$Deadline=[datetime]::MaxValue)
    $ownDeadline=$Deadline -eq [datetime]::MaxValue
    if($ownDeadline){$Deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.PiaProtectedTimeout)}
    $connectSent=$false;$confirmationRead=$false;$checkConnect=$true;$lastColor='Unknown';$lastDetail=''
    Write-FlowStatus ("Waiting up to $($Config.PiaProtectedTimeout)s for the PIA top bar to turn green at $Location.") -Key PiaProtectedWait -Emulator
    while((Get-LauncherVpnTime) -lt $deadline){
        Assert-PoolSetupTurn
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while waiting for the PIA top bar to turn green.')}
        try{
            if($checkConnect){
                $clicked=[bool](Invoke-LauncherPiaAction confirm -Deadline $deadline)
                $confirmationRead=$true
                if($clicked){
                    $connectSent=$true
                    if($ownDeadline){$deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.PiaProtectedTimeout)}
                    Write-FlowStatus 'PIA Connect clicked. Waiting for the top bar to turn green.' -Key PiaConnectPrompt -Emulator
                }
            }
            $screen=Get-LauncherPiaVisualUi $deadline
            $lastColor=Get-LauncherPiaColor $screen;$lastDetail=$screen.DocumentElement.GetAttribute('vpn-color-detail')
            if($confirmationRead -and (Test-LauncherPiaProtected $screen $Location)){return}
            if($lastColor -ceq 'Red'){
                Write-FlowStatus ('PIA is disconnected. Retrying '+$Location+'.') -Key PiaRedRetry -Emulator
                return 'RetrySameLocation'
            }
            $checkConnect=-not $connectSent -and (Get-LauncherPiaColor $screen) -cne 'Yellow'
        }catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch [OperationCanceledException]{throw}
        catch [TimeoutException]{if($_.Exception.Data['PiaScreenshotUnavailable']){throw}}
        $remaining=[int][math]::Ceiling(($deadline-(Get-LauncherVpnTime)).TotalSeconds)
        if($remaining -gt 0){Wait-FlowPause ([math]::Min([int]$Config.VpnPollInterval,$remaining))}
    }
    $detail=if($lastDetail){' '+$lastDetail}else{''}
    if($lastColor -ceq 'Unknown'){throw (New-LauncherPiaColorUnavailable 'waiting for a readable connection color' $lastDetail)}
    throw [TimeoutException]::new(('PIA timed out: the top bar did not turn green. Last color: '+$lastColor+'.'+$detail))
}
function Wait-LauncherPiaColor {
    param([scriptblock]$Condition,[datetime]$Deadline,[string]$Stage)
    $lastDetail=''
    while((Get-LauncherVpnTime) -lt $Deadline){
        Assert-PoolSetupTurn
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while checking PIA color.')}
        try{$screen=Get-LauncherPiaVisualUi $Deadline;$lastDetail=$screen.DocumentElement.GetAttribute('vpn-color-detail');if(& $Condition $screen){return $screen}}catch [TimeoutException]{if($_.Exception.Data['PiaScreenshotUnavailable']){throw}}
        $remaining=[int][math]::Ceiling(($Deadline-(Get-LauncherVpnTime)).TotalSeconds)
        if($remaining -gt 0){Wait-FlowPause ([math]::Min([int]$Config.VpnPollInterval,$remaining))}
    }
    throw (New-LauncherPiaColorUnavailable $Stage $lastDetail)
}
function Assert-LauncherPiaEmulatorsClosed {
    param($Settings=$Config)
    $inventory=Get-BootInventory $Settings
    if(@($inventory.Values|Where-Object{$_.ProcessId -gt 0 -or $_.AndroidStarted -or $_.UiProcessId -gt 0 -or $_.VmProcessId -gt 0}).Count){throw 'Close every LDPlayer instance before creating the PIA server-group cache.'}
    foreach($process in @(Get-Process -Name dnplayer,ld9boxheadless -ErrorAction SilentlyContinue)){
        try{if(-not $process.HasExited){throw 'An emulator process is still closing. Wait for it to exit, then reload the PIA groups.'}}finally{$process.Dispose()}
    }
}
function Test-LauncherRunningGameApp {
    $packages=@($Config.GamePackages|Where-Object{$_ -match '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$'}|Select-Object -Unique)
    if(-not $packages.Count){return $false}
    $command='shell pidof '+($packages -join ' ')+'; echo PIA_GAME_CHECK_DONE:$?'
    $deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout)
    for($attempt=0;$attempt -lt 2;$attempt++){
        try{
            $reply=Invoke-LauncherPiaNative $command $deadline -AllowUnacknowledged
            if($reply -match '(?m)^PIA_GAME_CHECK_DONE:([01])\s*$'){
                $status=[int]$Matches[1]
                $body=[regex]::Replace($reply,'(?m)^PIA_GAME_CHECK_DONE:[01]\s*$','').Trim()
                if($status -eq 1 -and -not $body){return $false}
                if($status -eq 0 -and $body -match '^\d+(?:\s+\d+)*$'){return $true}
            }
        }catch [TimeoutException]{}
        $remaining=[int][math]::Ceiling(($deadline-(Get-LauncherVpnTime)).TotalSeconds)
        if($attempt -eq 0 -and $remaining -gt 0){Wait-FlowPause ([math]::Min([int]$Config.VpnPollInterval,$remaining))}else{break}
    }
    $failure=[TimeoutException]::new('Android game-app process information is unavailable.')
    $failure.Data['PiaGameCheckUnavailable']=$true;throw $failure
}
function Get-LauncherPiaNodes {
    param($Screen)
    return @($Screen.SelectNodes('//node')|Where-Object{$_.GetAttribute('package') -ceq 'com.privateinternetaccess.android' -and $_.GetAttribute('visible') -cne 'false'})
}
function Invoke-LauncherPiaAssignedConnection {
    param($Assignment,[switch]$ReuseVisibleScreen)
    $location=Get-LauncherPiaCandidate
    if($location.Id -cne $Assignment.LocationId){throw 'The saved PIA location changed before reconnecting. Its assignment was kept.'}
    $script:PiaSelectedLocation=[string]$location.Name
    $deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout);$screen=$null
    if($ReuseVisibleScreen){$current=Get-LauncherPiaVisualUi $deadline;if(Test-LauncherPiaReady $current){$screen=$current}}
    if(-not $screen){
        Open-LauncherPia
        $deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout)
        $screen=Wait-LauncherPiaColor {param($ui)Test-LauncherPiaReady $ui} $deadline 'waiting for the PIA top-bar color'
    }
    Initialize-LauncherPiaReader
    $deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout)
    $selected=Get-LauncherPiaUi $deadline
    if(-not (Test-LauncherPiaLocation $selected ([string]$location.Name))){
        Write-FlowStatus ('Selecting saved PIA location: '+$location.Name+'.') -Key PiaLocation -Emulator
        Invoke-LauncherPiaAction locations -Deadline $deadline
        Wait-FlowPause ([math]::Max(1,[int]$Config.VpnPollInterval))
        $deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout)
        Invoke-LauncherPiaAction search $location.Name $deadline
        $found=$false
        while((Get-LauncherVpnTime) -lt $deadline){
            if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while selecting the saved PIA location.')}
            $found=[bool](Invoke-LauncherPiaAction select $location.Name $deadline)
            if($found){break}
            $remaining=($deadline-(Get-LauncherVpnTime)).TotalSeconds
            if($remaining -gt 0){Wait-FlowPause ([math]::Min([math]::Max(1,[int]$Config.VpnPollInterval),$remaining))}
        }
        if(-not $found){throw [TimeoutException]::new('The saved PIA location did not appear in search. Retrying the same assigned location.')}
        $null=Invoke-LauncherPiaAction confirm -Deadline $deadline
        $screen=Wait-LauncherPiaColor {param($ui)Test-LauncherPiaReady $ui} $deadline 'returning to the PIA main screen'
    }
    while($true){
        Write-FlowStatus ('Reconnecting saved PIA location: '+$location.Name+'.') -Key PiaLocation -Emulator
        $deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout)
        Wait-LauncherPiaOff $screen $deadline -RetryUntilRed
        $deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.PiaProtectedTimeout);$connecting=$false
        Write-FlowStatus ("PIA is off (red). Connecting; waiting up to $($Config.PiaProtectedTimeout)s after yellow for green.") -Key PiaProtectedWait -Emulator
        while($true){
            Assert-PoolSetupTurn
            if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while reconnecting the saved PIA location.')}
            $readDeadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout)
            $screen=Get-LauncherPiaVisualUi $readDeadline;$color=Get-LauncherPiaColor $screen
            if($color -ceq 'Green'){return [string]$location.Name}
            if($color -ceq 'Red'){
                $connecting=$false;$deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.PiaProtectedTimeout)
                try{Invoke-LauncherPiaAction connect -Deadline $readDeadline}
                catch [System.Management.Automation.PipelineStoppedException]{throw}
                catch [OperationCanceledException]{throw}
                catch [TimeoutException]{if($_.Exception.Data['PiaScreenshotUnavailable']){throw}}
            }elseif($color -ceq 'Yellow'){
                if(-not $connecting){$connecting=$true;$deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.PiaProtectedTimeout)}
                if((Get-LauncherVpnTime) -ge $deadline){
                    Write-FlowStatus 'PIA stayed yellow past the connection timeout. Disconnecting and retrying the same saved location.' -Key PiaYellowRetry -Emulator
                    break
                }
            }elseif((Get-LauncherVpnTime) -ge $deadline){throw (New-LauncherPiaColorUnavailable 'waiting for the saved location connection color' $screen.DocumentElement.GetAttribute('vpn-color-detail'))}
            $pause=[math]::Max(1,[int]$Config.VpnPollInterval)
            if($color -cne 'Red'){$pause=[math]::Min($pause,[math]::Max(1,($deadline-(Get-LauncherVpnTime)).TotalSeconds))}
            Wait-FlowPause $pause
        }
    }
}
function Invoke-LauncherPiaConnection {
    param([switch]$ReuseVisibleScreen)
    $assignment=Read-LauncherPiaAssignment
    if($assignment){return (Invoke-LauncherPiaAssignedConnection $assignment -ReuseVisibleScreen:$ReuseVisibleScreen)}
    $deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout)
    $screen=$null
    if($ReuseVisibleScreen){
        $current=Get-LauncherPiaVisualUi $deadline
        if(Test-LauncherPiaReady $current){$screen=$current}
    }
    if(-not $screen){
        Open-LauncherPia
        $deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout)
        $screen=Wait-LauncherPiaColor {
            param($screen)
            return (Test-LauncherPiaReady $screen)
        } $deadline 'waiting for the PIA top-bar color'
    }
    Initialize-LauncherPiaReader
    $connectionLocation='';$connectDeadline=[datetime]::MaxValue
    while($true){
        $location=Get-LauncherPiaCandidate
        if($connectionLocation -ceq [string]$location.Id -and (Get-LauncherVpnTime) -ge $connectDeadline){throw (New-LauncherPiaConnectionTimeout $location)}
        $script:PiaSelectedLocation=[string]$location.Name
        Write-FlowStatus ('PIA location: '+$location.Name+'.') -Key PiaLocation -Emulator
        $deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout)
        Invoke-LauncherPiaAction locations -Deadline $deadline
        Wait-FlowPause ([math]::Max(1,[int]$Config.VpnPollInterval))
        $deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout)
        Invoke-LauncherPiaAction search $location.Name $deadline
        $searchSeen=$false;$found=$false;$unmatched=0
        $script:PiaPendingProtected=@{Boot=$script:AppDataBootIdentity;Group=$Config.PiaServerGroup;Location=[string]$location.Name}
        while((Get-LauncherVpnTime) -lt $deadline){
            Assert-PoolSetupTurn
            try{
                $found=[bool](Invoke-LauncherPiaAction select $location.Name $deadline)
                if($found){break}
                $searchSeen=$true;$unmatched++;if($unmatched -ge 2){break}
            }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{throw}catch [TimeoutException]{
                $seen=Get-LauncherPiaVisualUi $deadline
                if((Get-LauncherPiaColor $seen) -in @('Green','Yellow')){$found=$true;break}
                $searchSeen=$false;$unmatched=0
            }
            $remaining=[int][math]::Ceiling(($deadline-(Get-LauncherVpnTime)).TotalSeconds)
            if($remaining -gt 0){Wait-FlowPause ([math]::Min([int]$Config.VpnPollInterval,$remaining))}
        }
        if(-not $found){
            if(-not $searchSeen){throw [TimeoutException]::new('PIA closed, crashed or stopped responding during search.')}
            if(Read-LauncherPiaAssignment){throw [TimeoutException]::new('The saved PIA location did not appear in search. Retrying the same assigned location.')}
            $script:PiaRejected[[string]$location.Id]=$true
            Write-FlowStatus ('PIA search did not show '+$location.Name+'. Choosing another location.') -Key PiaMissing -Emulator
            $deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout)
            Invoke-LauncherPiaAction back -Deadline $deadline
            $null=Wait-LauncherPiaColor {param($screen)Test-LauncherPiaReady $screen} $deadline 'returning to the location selector'
            continue
        }
        if($connectionLocation -cne [string]$location.Id){$connectionLocation=[string]$location.Id;$connectDeadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.PiaProtectedTimeout)}
        try{$connection=Wait-LauncherPiaProtected $location.Name -Deadline $connectDeadline}
        catch [TimeoutException]{
            if($_.Exception.Data['PiaScreenshotUnavailable']){throw}
            throw (New-LauncherPiaConnectionTimeout $location $_.Exception)
        }
        if($connection -ceq 'RetrySameLocation'){
            $remaining=($connectDeadline-(Get-LauncherVpnTime)).TotalSeconds
            if($remaining -gt 0){Wait-FlowPause ([math]::Min($remaining,[math]::Max(1,[int]$Config.VpnPollInterval)))}
            continue
        }
        return $location.Name
    }
}
function Invoke-LauncherPiaWindowCapture {
    param($Entry,[int]$Milliseconds=5000)
    $watch=[Diagnostics.Stopwatch]::StartNew();$process=$null;$job=$null;$started=$false;$wasMinimized=$false
    try{
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before PIA capture.')}
        Initialize-LauncherPiaColorsNative
        $wasMinimized=[LauncherPiaColorPixels]::IsMinimizedWindow($Entry.Handle,$Entry.ProcessId)
        $file=Get-LauncherPiaReaderFile (Get-LauncherPiaCaptureHost)
        $null=New-LauncherAccountFormJob ([IntPtr]::Zero)
        $remaining=$Milliseconds-[int]$watch.ElapsedMilliseconds
        if($remaining -le 0){throw [IO.IOException]::new('PIA capture preparation reached its deadline.')}
        $stopArgument=if($Config.StopFilePath){[string]$Config.StopFilePath}else{'-'}
        $captureArguments=@([string]$Entry.Handle,[string]$Entry.Renderer,[string]$Entry.ProcessId,[string]$Entry.ResolutionWidth,[string]$Entry.ResolutionHeight,[string]$remaining,$stopArgument)
        $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=$file;$info.Arguments=($captureArguments|ForEach-Object{ConvertTo-NativeArgument $_}) -join ' ';$info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
        $process=[Diagnostics.Process]::new();$process.StartInfo=$info
        if(-not $process.Start()){throw [IO.IOException]::new('PIA capture helper did not start.')};$started=$true
        $job=New-LauncherAccountFormJob $process.Handle
        $stdout=$process.StandardOutput.ReadToEndAsync();$stderr=$process.StandardError.ReadToEndAsync()
        while(-not $process.WaitForExit(40)){
            if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped during PIA capture.')}
            if($watch.ElapsedMilliseconds -ge $Milliseconds){throw [IO.IOException]::new('PIA window capture timed out. The capture helper was stopped; the next check will start fresh.')}
        }
        $remaining=[int][math]::Max(1,$Milliseconds-$watch.ElapsedMilliseconds)
        if(-not [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($stdout,$stderr),$remaining)){throw [IO.IOException]::new('PIA capture output timed out.')}
        $output=$stdout.GetAwaiter().GetResult().Trim()
        if($output -match '^PIA_CAPTURE_ERROR\|([A-Za-z0-9+/=]+)$'){throw [IO.IOException]::new([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Matches[1])))}
        if($process.ExitCode -ne 0 -or $output.Length -gt 16384 -or $output -notmatch '^PIA_CAPTURE_OK\|(Green|Yellow|Red|Unknown)\|([01])\|(\d+)\|(\d+)\|([A-Za-z0-9+/=]*)$'){throw [IO.IOException]::new('PIA capture helper returned an invalid result.')}
        return @{Color=$Matches[1];Visible=($Matches[2] -ceq '1');Width=[int]$Matches[3];Height=[int]$Matches[4];Detail=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Matches[5]))}
    }finally{
        if($job){$job.Dispose()}
        if($process){if($started){try{if(-not $process.HasExited){$process.Kill()};$null=$process.WaitForExit(250)}catch{}};$process.Dispose()}
        if($wasMinimized){[LauncherPiaColorPixels]::PreserveMinimizedWindow($Entry.Handle,$Entry.ProcessId)}
    }
}
function Get-LauncherPiaPoolKeys {
    param([string]$Selection,$Groups)
    $selection=ConvertTo-LauncherPiaPoolSelection $Selection
    if($selection -ceq 'ALL'){return @($Groups|ForEach-Object{[string]$_.Country})}
    return @($selection -split ','|Where-Object{$_})
}
function Get-LauncherPiaUiStamp {
    $stamp=[Collections.Generic.List[string]]::new()
    foreach($path in @((Join-Path $Ui.Directory 'pia-server-groups.json'),$Ui.ConfigPath)){
        if([IO.File]::Exists($path)){$file=Get-Item -LiteralPath $path;$stamp.Add($file.Length.ToString()+':'+$file.LastWriteTimeUtc.Ticks.ToString())}else{$stamp.Add('missing')}
    }
    return ($stamp -join '|')
}
function Hide-LauncherPia {
    $null=Invoke-LauncherPiaNative 'shell input keyevent 3'
}
function Get-LauncherPiaUi {
    param([datetime]$Deadline=[datetime]::MaxValue)
    $output=Invoke-LauncherPiaNative ('shell CLASSPATH='+$script:PiaReaderPath+':/system/framework/uiautomator.jar app_process /system/bin PiaUi read-native') $Deadline
    $start=$output.IndexOf('<?xml');if($start -lt 0){throw [TimeoutException]::new('PIA location elements are unavailable.')}
    $end=$output.IndexOf('</hierarchy>',$start);if($end -lt 0){throw [TimeoutException]::new('PIA returned incomplete location elements.')}
    try{[xml]$ui=$output.Substring($start,$end+12-$start)}catch{throw [TimeoutException]::new('PIA returned invalid location elements.')}
    return $ui
}
function New-LauncherPiaGroupControl {
    param($Panel)
    $button=if('LauncherDarkButton' -as [type]){New-Object LauncherDarkButton}else{[Windows.Forms.Button]::new()}
    $button.Text='PIA countries - refresh first';$button.AccessibleName='Choose PIA country groups';$button.Enabled=$false;$button.Dock='Fill';$button.Margin=[Windows.Forms.Padding]::new(0)
    $button.AutoEllipsis=$true;$button.TextAlign='MiddleLeft';$button.Padding=[Windows.Forms.Padding]::new(6,0,0,0)
    $box=[Windows.Forms.Panel]::new();$box.BorderStyle='FixedSingle';$box.Size=[Drawing.Size]::new(258,32);$box.Margin=[Windows.Forms.Padding]::new(0,4,6,4);$box.AccessibleName='PIA countries and refresh'
    $Panel.Controls.Add($box);$Ui.PiaGroupBox=$box
    $refresh=if('LauncherDarkButton' -as [type]){New-Object LauncherDarkButton}else{[Windows.Forms.Button]::new()}
    $refresh.Text='Refresh';$refresh.Dock='Right';$refresh.Width=68;$refresh.AccessibleName='Refresh PIA country list';$refresh.Margin=[Windows.Forms.Padding]::new(0)
    $box.Controls.Add($button);$box.Controls.Add($refresh);$Ui.PiaRefresh=$refresh
    $list=[Windows.Forms.CheckedListBox]::new();$list.CheckOnClick=$true;$list.DisplayMember='Label';$list.BorderStyle='None';$list.IntegralHeight=$false;$list.Size=[Drawing.Size]::new(340,320);$list.AccessibleName='Countries included in the random PIA location pool'
    $list.BackColor=[Drawing.Color]::FromArgb(24,32,44);$list.ForeColor=[Drawing.Color]::FromArgb(225,232,240);$list.Font=$Panel.Font
    $hostControl=[Windows.Forms.ToolStripControlHost]::new($list);$hostControl.AutoSize=$false;$hostControl.Size=$list.Size;$hostControl.Margin=[Windows.Forms.Padding]::new(0);$hostControl.Padding=[Windows.Forms.Padding]::new(0)
    $popup=[Windows.Forms.ToolStripDropDown]::new();$popup.Padding=[Windows.Forms.Padding]::new(6);$popup.BackColor=$list.BackColor;$null=$popup.Items.Add($hostControl)
    $Ui.PiaGroupList=$list;$Ui.PiaGroupMenu=$popup
    $box.Add_Disposed({if($Ui.PiaGroupMenu){$Ui.PiaGroupMenu.Dispose()}})
    $button.Add_Click({if($Ui.PiaGroupsUnavailable -or (Test-LauncherRunning $Ui.Directory)){return};$Ui.PiaGroupMenu.Show($Ui.PiaGroup,[Drawing.Point]::new(0,$Ui.PiaGroup.Height))})
    $list.Add_ItemCheck({
        param($sender,$event)
        if($Ui.LoadingPiaGroups){return}
        if(Test-LauncherRunning $Ui.Directory){$event.NewValue=$event.CurrentValue;return}
        $keys=@(for($index=0;$index -lt $sender.Items.Count;$index++){
            $checked=if($index -eq $event.Index){$event.NewValue -eq [Windows.Forms.CheckState]::Checked}else{$sender.GetItemChecked($index)}
            if($checked){[string]$sender.Items[$index].Country}
        })
        try{Save-LauncherPiaGroupSelection ($keys -join ',')}catch{$event.NewValue=$event.CurrentValue;Add-LauncherUiLog ('PIA choices could not be saved: '+$_.Exception.Message+"`r`n")}
    })
    $refresh.Add_Click({
        if($Ui.LoadingPiaGroups -or (Test-LauncherRunning $Ui.Directory)){return}
        try{Update-LauncherPiaGroupChoices -Load;Add-LauncherUiLog "PIA country list refreshed.`r`n"}
        catch{
            $message=$_.Exception.Message;Update-LauncherPiaGroupChoices;Add-LauncherUiLog ($message+"`r`n")
            if($Ui.Form){[Windows.Forms.MessageBox]::Show($Ui.Form,$message,'PIA countries',[Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Warning)|Out-Null}
        }
    })
    return $button
}
function Update-LauncherPiaGroupChoices {
    param([switch]$Load,[switch]$ReloadSelection)
    if(-not $Ui.PiaGroup -or -not $Ui.PiaGroupList){return}
    $Ui.LoadingPiaGroups=$true
    try{
        $settings=Read-FlowConfig $Ui.ConfigPath;$cache=Read-LauncherPiaGroups $settings
        if($Load){$cache=Initialize-LauncherPiaGroups $settings -Refresh}
        $Ui.PiaGroupsUnavailable=(-not $cache);$Ui.PiaCachedGroups=if($cache){@($cache.Groups)}else{@()}
        $selection=ConvertTo-LauncherPiaPoolSelection ([string]$settings.PiaServerGroup);$keys=@(Get-LauncherPiaPoolKeys $selection $Ui.PiaCachedGroups)
        $choices=@(foreach($group in @($Ui.PiaCachedGroups|Sort-Object @{Expression={if($_.Country -eq 'SINGLE'){0}else{1}}},@{Expression={@($_.Locations|Where-Object{-not $_.Offline}).Count};Descending=$true},Name)){
            [pscustomobject]@{Country=[string]$group.Country;Label=($group.Name+' ('+@($group.Locations|Where-Object{-not $_.Offline}).Count+')')}
        })
        $fingerprint=(($choices|ForEach-Object{$_.Country+'|'+$_.Label}) -join "`n")+'|'+$selection
        $Ui.PiaGroup.Enabled=([bool]$cache -and -not (Test-LauncherRunning $Ui.Directory))
        if($fingerprint -cne $Ui.PiaChoicesFingerprint -or $ReloadSelection){
            $Ui.PiaGroupList.BeginUpdate()
            try{
                $Ui.PiaGroupList.Items.Clear()
                foreach($choice in $choices){$null=$Ui.PiaGroupList.Items.Add($choice,($keys -ccontains $choice.Country))}
            }finally{$Ui.PiaGroupList.EndUpdate()}
            $Ui.PiaChoicesFingerprint=$fingerprint
        }
        $Ui.PiaSelectedCountry=$selection
        Update-LauncherPiaPoolLabel
    }catch{
        $Ui.PiaGroupsUnavailable=$true;$Ui.PiaCachedGroups=@();$Ui.PiaChoicesFingerprint=$null;$Ui.PiaGroupList.Items.Clear();$Ui.PiaGroup.Enabled=$false
        Update-LauncherPiaPoolLabel
        if($Load){throw}
    }finally{$Ui.PiaUiStamp=Get-LauncherPiaUiStamp;$Ui.LoadingPiaGroups=$false}
}
function Invoke-LauncherPiaAction {
    param([ValidateSet('locations','back','cancel','confirm','connect','disconnect','search','select')][string]$Action,[string]$Value,[datetime]$Deadline=[datetime]::MaxValue)
    if($Action -in @('connect','disconnect','locations','back')){
        $color=$null
        if($Action -ne 'back'){
            $color=Get-LauncherPiaScreenshotColor $Deadline
            if(-not $color.Visible){throw (New-LauncherPiaColorUnavailable 'the PIA window could not be read' ([string]$color.Detail))}
            if(($Action -eq 'disconnect' -and $color.Color -eq 'Red') -or ($Action -eq 'connect' -and $color.Color -in @('Green','Yellow'))){return}
            if($color.Color -eq 'Unknown'){throw (New-LauncherPiaColorUnavailable 'the top-bar color is not ready' ([string]$color.Detail))}
        }
        $width=480;$height=270
        if($script:PiaScreenshotSize -and $script:PiaScreenshotSize.Boot -eq $script:AppDataBootIdentity){$width=[int]$script:PiaScreenshotSize.Width;$height=[int]$script:PiaScreenshotSize.Height}
        elseif($script:CurrentEmulatorInstance -and $script:CurrentEmulatorInstance.ResolutionWidth -gt 0){$width=[int]$script:CurrentEmulatorInstance.ResolutionWidth;$height=[int]$script:CurrentEmulatorInstance.ResolutionHeight}
        $x=[int][math]::Round($width/2.0)
        $y=[int][math]::Round($(if($Action -eq 'locations'){156}else{84})*$height/270.0)
        $input='input tap '+$x+' '+$y
        if($Action -eq 'back'){$input='input keyevent 4'}
        $power=$Action -in @('connect','disconnect')
        $command='shell '+$input+$(if($power){''}else{' && echo PIA_CONTROL_OK'})
        if($Action -eq 'locations'){Invoke-LauncherPiaLocationTap $command $Deadline;return}
        $output=Invoke-LauncherPiaNative $command $Deadline -AllowUnacknowledged:$power
        if(-not $power -and $output -notmatch '(?m)^PIA_CONTROL_OK\s*$'){throw [TimeoutException]::new('PIA control did not respond.')}
        return
    }
    $argument=if($Value){' '+[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Value))}else{''}
    $command='shell CLASSPATH='+$script:PiaReaderPath+':/system/framework/uiautomator.jar app_process /system/bin PiaUi '+$Action+$argument
    if($Action -eq 'search'){$command+=' && input keyevent 66'}
    $output=Invoke-LauncherPiaNative $command $Deadline
    if($Action -eq 'select' -and $output -match '(?m)^PIA_LOCATION_MISSING\s*$'){return $false}
    if($Action -eq 'confirm' -and $output -match '(?m)^PIA_CONNECT_ABSENT\s*$'){return $false}
    if($output -notmatch '(?m)^PIA_ACTION_OK\s*$'){throw [TimeoutException]::new("PIA control unavailable: $Action.")}
    if($Action -in @('select','confirm')){return $true}
}
function Initialize-LauncherPiaReader {
    if($script:PiaReaderBoot -eq $script:AppDataBootIdentity -and $script:PiaReaderPath){return}
    $reader=Get-LauncherPiaReader
    $path='/data/local/tmp/launcher-pia-'+$reader.Sha256.Substring(0,16).ToLowerInvariant()+'.dex'
    $local=Get-LauncherPiaReaderFile $reader
    for($attempt=1;$attempt -le 2;$attempt++){
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while preparing PIA controls.')}
        try{
            $null=Invoke-NoRootNative @('adb','--index',"$InstanceIndex",'--command',('push '+(ConvertTo-NativeArgument $local)+' '+$path)) ([int]$Config.CommandTimeout)
            $output=Invoke-LauncherPiaNative ('shell sha256sum '+$path)
            if($output -match ('(?i)\b'+[regex]::Escape($reader.Sha256)+'\b')){$script:PiaReaderBoot=$script:AppDataBootIdentity;$script:PiaReaderPath=$path;return}
        }catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch [OperationCanceledException]{throw}
        catch [TimeoutException]{}
        if($attempt -lt 2){Wait-FlowPause ([math]::Max(1,[int]$Config.UniversalAdbInterval))}
    }
    $failure=[TimeoutException]::new('PIA controls are not ready: Android did not confirm the UI reader checksum after two transfers.')
    $failure.Data['PiaReaderUnavailable']=$true;throw $failure
}
function Test-LauncherPiaNodeId {
    param($Node,[string]$Id)
    return $Node.GetAttribute('resource-id').EndsWith($Id,[StringComparison]::Ordinal)
}
function Assert-LauncherPiaAndroidSystem {
    param([long]$ExpectedBoot,[switch]$Force)
    $now=Get-LauncherVpnTime
    if(-not $Force -and $script:PiaSystemUiCheckBoot -eq $ExpectedBoot -and $script:PiaSystemUiCheckUtc -and ($now-$script:PiaSystemUiCheckUtc).TotalSeconds -lt 10){return}
    $script:PiaSystemUiCheckBoot=$ExpectedBoot;$script:PiaSystemUiCheckUtc=$now
    try{$windows=Invoke-LauncherPiaNative 'shell dumpsys -t 3 window windows' ($now.AddSeconds([math]::Min(6,[int]$Config.CommandTimeout)))}
    catch [System.Management.Automation.PipelineStoppedException]{throw}
    catch [OperationCanceledException]{throw}
    catch [TimeoutException]{return}
    $reason=Get-LauncherPiaSystemUiFailure $windows
    if(-not $reason){return}
    $instance=Get-NoRootInstance
    if(-not $instance -or $instance.ProcessId -ne $ExpectedBoot){$signal=[OperationCanceledException]::new('The emulator process changed before System UI recovery. Setup will check the current instance.');$signal.Data['PoolNeedsSetup']=$true;throw $signal}
    Write-FlowStatus ($reason+' Restarting this emulator.') -Key PiaSystemUi -Emulator
    Close-NoRootManagedInstance
    $script:PiaRecoveryPending=$false;$script:PiaReaderBoot=0;$script:PiaPendingProtected=$null;$script:VpnVerifiedBoot=0;$script:NoRootReadyBoot=0;$script:NoRootAdbCheckedBoot=0;$script:PiaSystemUiCheckUtc=$null;$script:RequiredAppsCheckedKey=$null
    Invoke-SpacedEmulatorLaunch -Relaunch
    $signal=[OperationCanceledException]::new('System UI recovery restarted the emulator. Normal setup will continue on its next turn.');$signal.Data['PoolNeedsSetup']=$true;throw $signal
}
function Read-LauncherPiaGroups {
    param($Settings=$Config)
    $path=Get-LauncherPiaCachePath $Settings
    if(-not [IO.File]::Exists($path)){return $null}
    try{
        if((Get-Item -LiteralPath $path).Length -gt 4194304){throw 'Oversized cache.'}
        $cache=ConvertFrom-Json ([IO.File]::ReadAllText($path));$seen=@{}
        $source=[IO.Path]::GetFullPath((Join-Path $Settings.LdPlayerInstallPath 'vms\leidian0\data.vmdk'))
        if($cache.Version -ne 2 -or $cache.SourcePath -ine $source -or -not @($cache.Groups).Count){throw 'Wrong cache source or version.'}
        $ids=@{};$singleCountries=@{}
        foreach($group in @($cache.Groups)){
            $singleGroup=$group.Country -ceq 'SINGLE'
            if($group.Country -cnotmatch '^(?:[A-Z]{2}|SINGLE)$' -or $seen.ContainsKey([string]$group.Country) -or -not $group.Name -or -not @($group.Locations).Count -or (-not $singleGroup -and @($group.Locations).Count -lt 2)){throw 'Invalid country group.'}
            $seen[[string]$group.Country]=$true
            foreach($location in @($group.Locations)){
                if($location.Country -cnotmatch '^[A-Z]{2}$' -or (-not $singleGroup -and $location.Country -cne $group.Country) -or $location.Id -notmatch '^[A-Za-z0-9_.-]{1,120}$' -or $ids.ContainsKey([string]$location.Id) -or -not $location.Name -or $location.Name.Length -gt 160 -or $location.Name -match '[\x00-\x1f]'){throw 'Invalid location.'}
                $ids[[string]$location.Id]=$true
                if($singleGroup){if($singleCountries.ContainsKey([string]$location.Country)){throw 'Duplicate single-location country.'};$singleCountries[[string]$location.Country]=$true}
            }
        }
        foreach($country in $singleCountries.Keys){if($seen.ContainsKey($country)){throw 'A country belongs to more than one group.'}}
        return $cache
    }catch{return $null}
}
function Get-LauncherPiaSystemUiFailure {
    param([string]$Windows)
    $title='(?:Application Not Responding|Application Error):\s*(?:com\.android\.systemui|System\s*UI)(?=\s|\})'
    $active=[regex]::Match($Windows,('(?im)^\s*(?:mCurrentFocus|mFocusedWindow)=Window\{[^\r\n]*'+$title))
    if($active.Success){return 'Android System UI is not responding or has crashed.'}
    foreach($block in [regex]::Matches($Windows,'(?ms)^[\t ]*Window #\d+ Window\{[^\r\n]*\r?\n.*?(?=^[\t ]*Window #\d+ Window\{|\z)')){
        $header=($block.Value -split '\r?\n',2)[0]
        if($header -notmatch $title){continue}
        if($block.Value -match 'mHasSurface=false|isOnScreen=false|isVisible=false|mViewVisibility=0x[48]'){continue}
        if($block.Value -match 'mHasSurface=true|isOnScreen=true|isVisible=true|mViewVisibility=0x0'){return 'Android System UI is not responding or has crashed.'}
    }
    return ''
}
function Test-LauncherPiaInternet {
    $reply=Invoke-LauncherPiaNative 'shell ping -c 3 -W 5 google.com; echo LAUNCHER_PING_DONE'
    if($reply -notmatch '(?m)^LAUNCHER_PING_DONE\s*$'){throw [TimeoutException]::new('Android did not finish the VPN ping check.')}
    return ($reply -match '(?m)^\s*3 packets transmitted,\s*3 (?:packets )?received,')
}
function ConvertTo-LauncherPiaGroups {
    param([string]$Preferences)
    [xml]$xml=$Preferences
    $entry=$xml.map.ChildNodes|Where-Object{$_.NodeType -eq 'Element' -and $_.GetAttribute('name') -eq 'persist_region_entry'}|Select-Object -First 1
    if(-not $entry){throw 'PIA has no cached server locations in LDPlayer 0. Open PIA there once, load its locations, then close every instance.'}
    $payload=ConvertFrom-Json $entry.InnerText
    $response=$payload.regionsResponse;if($response -is [string]){$response=ConvertFrom-Json $response}
    $locations=[Collections.Generic.List[object]]::new();$ids=@{}
    foreach($region in @($response.regions)){
        $country=([string]$region.country).ToUpperInvariant();$id=[string]$region.id;$name=[string]$region.name
        if($country -notmatch '^[A-Z]{2}$' -or $id -notmatch '^[A-Za-z0-9_.-]{1,120}$' -or -not $name -or $name.Length -gt 160 -or $name -match '[\x00-\x1f]' -or $ids.ContainsKey($id)){throw 'PIA cached server locations are incomplete or contain duplicate IDs.'}
        $ids[$id]=$true;$locations.Add([pscustomobject]@{Id=$id;Name=$name;Country=$country;Offline=($region.offline -eq $true)})
    }
    $countries=@($locations|Group-Object Country|Sort-Object Name)
    $groups=@(foreach($group in @($countries|Where-Object{$_.Count -gt 1})){
        $label=switch($group.Name){'US'{'US'};'GB'{'UK'};'AU'{'Australia'};'CA'{'Canada'};default{try{([Globalization.RegionInfo]::new($group.Name)).EnglishName}catch{$group.Name}}}
        [pscustomobject]@{Country=$group.Name;Name=$label;Locations=@($group.Group|Sort-Object Name)}
    })
    $single=@($countries|Where-Object Count -eq 1|ForEach-Object{$_.Group}|Sort-Object Name)
    if($single.Count){$groups+=@([pscustomobject]@{Country='SINGLE';Name='Single-location countries';Locations=$single})}
    if(-not $groups.Count){throw 'PIA has no cached server locations.'}
    return $groups
}
function Get-LauncherPiaReaderFile {
    param($Reader)
    $directory=Join-Path (Get-LauncherConfigRoot $Config.ConfigFilePath) 'restore\pia-ui'
    $extension=if($Reader.Extension -ceq 'exe'){'exe'}else{'dex'}
    $path=Join-Path $directory ($Reader.Sha256.ToLowerInvariant()+'.'+$extension)
    $gate=[string]::Intern('Launcher.PiaReader.'+$path.ToLowerInvariant());[Threading.Monitor]::Enter($gate)
    try{
        if([IO.File]::Exists($path) -and (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ceq $Reader.Sha256){return $path}
        $null=[IO.Directory]::CreateDirectory($directory)
        $compressedStream=[IO.MemoryStream]::new([Convert]::FromBase64String($Reader.Base64))
        $gzip=[IO.Compression.GZipStream]::new($compressedStream,[IO.Compression.CompressionMode]::Decompress);$decodedStream=[IO.MemoryStream]::new()
        try{$gzip.CopyTo($decodedStream);$bytes=$decodedStream.ToArray()}finally{$gzip.Dispose();$compressedStream.Dispose();$decodedStream.Dispose()}
        $temporary=$path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
        try{
            [IO.File]::WriteAllBytes($temporary,$bytes)
            if((Get-FileHash -LiteralPath $temporary -Algorithm SHA256).Hash -cne $Reader.Sha256){throw 'The embedded PIA UI reader did not verify.'}
            if([IO.File]::Exists($path)){[IO.File]::Replace($temporary,$path,[NullString]::Value)}else{[IO.File]::Move($temporary,$path)}
        }finally{if([IO.File]::Exists($temporary)){[IO.File]::Delete($temporary)}}
        return $path
    }finally{[Threading.Monitor]::Exit($gate)}
}

function Get-LauncherPiaAvailableLocations {
    param($Settings=$Config)
    $locations=@($Settings.PiaLocations|Where-Object{$_ -and $_.Id -and $_.Name -and -not $_.Offline})
    if(-not $locations.Count){
        $null=Initialize-LauncherPiaGroups $Settings -RequireSelection -CachedOnly
        $locations=@($Settings.PiaLocations|Where-Object{$_ -and $_.Id -and $_.Name -and -not $_.Offline})
    }
    if(-not $locations.Count){throw [InvalidOperationException]::new('No usable PIA locations were loaded. Refresh the PIA server group before starting.')}
    return $locations
}
function Test-LauncherPiaId {
    param($Screen,[string]$Id)
    foreach($node in @(Get-LauncherPiaNodes $Screen)){if(Test-LauncherPiaNodeId $node $Id){return $true}}
    return $false
}
function Read-LauncherPiaPreferences {
    param([string]$Source)
    Initialize-OfflineDiskNative
    $disk=[LauncherOfflineDisk]::new($Source)
    try{
        $bytes=$disk.TryRead('data/com.privateinternetaccess.android/shared_prefs/com.privateinternetaccess.android_preferences.xml')
        if(-not $bytes -or $bytes.Length -gt 4194304){throw 'PIA server-location preferences are missing or invalid in LDPlayer 0.'}
        return [Text.Encoding]::UTF8.GetString($bytes)
    }finally{$disk.Dispose()}
}
function Invoke-LauncherPiaLocationTap {
    param([string]$Command,[datetime]$Deadline)
    if($Deadline -eq [datetime]::MaxValue){$Deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout)}
    while((Get-LauncherVpnTime) -lt $Deadline){
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while opening PIA locations.')}
        $output=''
        try{$output=Invoke-LauncherPiaNative $Command $Deadline -AllowUnacknowledged}
        catch [TimeoutException]{}
        if($output -match '(?m)^PIA_CONTROL_OK\s*$'){return}
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while opening PIA locations.')}
        if((Get-LauncherVpnTime) -ge $Deadline){break}
        try{
            $screen=Get-LauncherPiaUi $Deadline
            if(Test-LauncherPiaId $screen ':VpnRegionSelectionScreen:searchBar'){return}
        }catch [TimeoutException]{}
        if((Get-LauncherVpnTime) -ge $Deadline){break}
        $color=Get-LauncherPiaScreenshotColor $Deadline
        if(-not $color.Visible -or $color.Color -notin @('Green','Yellow','Red')){
            throw [TimeoutException]::new('PIA location search and top-bar colors are unavailable.')
        }
        Write-FlowStatus 'PIA is still on its main screen. Retrying the location selector.' -Key PiaSelectorRetry -Emulator
        $remaining=($Deadline-(Get-LauncherVpnTime)).TotalSeconds
        if($remaining -le 0){break}
        Wait-FlowPause ([math]::Min([math]::Max(1,[int]$Config.UniversalAdbInterval),$remaining))
    }
    throw [TimeoutException]::new('PIA location selector did not open before the action timeout.')
}
function Update-LauncherPiaPoolLabel {
    if(-not $Ui.PiaGroup){return}
    if($Ui.PiaGroupsUnavailable){$Ui.PiaGroup.Text='PIA countries - refresh first';return}
    $keys=@(Get-LauncherPiaPoolKeys ([string]$Ui.PiaSelectedCountry) $Ui.PiaCachedGroups)
    $groups=@($Ui.PiaCachedGroups|Where-Object{$keys -ccontains [string]$_.Country})
    $count=@($groups|ForEach-Object{$_.Locations}|Where-Object{-not $_.Offline}).Count
    $label=if(-not $groups.Count){'PIA countries - choose...'}elseif($groups.Count -eq 1){$groups[0].Name+' ('+$count+')'}else{'PIA: '+$groups.Count+' groups ('+$count+')'}
    $Ui.PiaGroup.Text=$label+' '+[char]0x25be
    $Ui.PiaGroup.AccessibleDescription=(($groups.Name -join ', ')+'. '+$count+' available locations. Checked groups are saved automatically.')
}
function Test-LauncherPiaUiReady {
    if(-not $Ui.PiaGroup -or $Ui.LoadingPiaGroups){return $false}
    if($Ui.PiaUiStamp -cne (Get-LauncherPiaUiStamp)){
        if($Ui.PiaGroupMenu -and $Ui.PiaGroupMenu.Visible){return $false}
        Update-LauncherPiaGroupChoices
    }
    if($Ui.PiaGroupsUnavailable){return $false}
    $keys=@(Get-LauncherPiaPoolKeys ([string]$Ui.PiaSelectedCountry) $Ui.PiaCachedGroups)
    $selected=@($Ui.PiaCachedGroups|Where-Object{$keys -ccontains [string]$_.Country})
    return ($keys.Count -gt 0 -and $selected.Count -eq $keys.Count -and @($selected|ForEach-Object{$_.Locations}|Where-Object{-not $_.Offline}).Count -gt 0)
}
function Wait-LauncherPiaOff {
    param($Screen,[datetime]$Deadline,[switch]$RetryUntilRed)
    while((Get-LauncherVpnTime) -lt $Deadline){
        Assert-PoolSetupTurn
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while turning PIA off.')}
        $state=Get-LauncherPiaPowerState $Screen
        if($state -eq 'Off'){return}
        if($state -eq 'Active'){
            if($RetryUntilRed){$Deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout)}
            Write-FlowStatus 'Turning PIA off; waiting for the red top bar.' -Key PiaDisconnect -Emulator
            try{Invoke-LauncherPiaAction disconnect -Deadline $Deadline}
            catch [System.Management.Automation.PipelineStoppedException]{throw}
            catch [OperationCanceledException]{throw}
            catch [TimeoutException]{}
        }
        $remaining=[int][math]::Ceiling(($Deadline-(Get-LauncherVpnTime)).TotalSeconds)
        if($remaining -gt 0){Wait-FlowPause ([math]::Min([int]$Config.VpnPollInterval,$remaining))}
        try{$Screen=Get-LauncherPiaVisualUi $Deadline}catch [TimeoutException]{$Screen=[xml]'<hierarchy foreground="" vpn-color="Unknown"></hierarchy>'}
    }
    if((Get-LauncherPiaPowerState $Screen) -ceq 'Unknown'){throw (New-LauncherPiaColorUnavailable 'waiting for a readable disconnection color' $Screen.DocumentElement.GetAttribute('vpn-color-detail'))}
    throw [TimeoutException]::new('PIA timed out: waiting for PIA to turn off.')
}
function Get-LauncherPiaCachePath {
    param($Settings=$Config)
    return (Join-Path (Get-LauncherConfigRoot $Settings.ConfigFilePath) 'pia-server-groups.json')
}
function Open-LauncherPia {
    Assert-PoolSetupTurn
    if(Get-NoRootRootMode){throw 'PIA cannot be opened while Android root is enabled.'}
    $script:PiaCaptureRetryBoot=0
    $script:PiaOpeningState=$null
    $script:PiaPendingProtected=$null
    if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before opening PIA.')}
    $result=Invoke-NoRootNative @('runapp','--index',"$InstanceIndex",'--packagename','com.privateinternetaccess.android') ([int]$Config.CommandTimeout)
    if(-not $result.Success){throw [TimeoutException]::new('PIA opening command did not complete. Retrying through normal recovery.')}
}
function Save-LauncherPiaGroupSelection {
    param([string]$Selection)
    if($Ui.LoadingPiaGroups -or (Test-LauncherRunning $Ui.Directory)){return}
    $selection=ConvertTo-LauncherPiaPoolSelection $Selection
    Set-LauncherConfigValues $Ui.ConfigPath @{PiaServerGroup=$selection}
    $Ui.PiaSelectedCountry=$selection
    Update-LauncherPiaPoolLabel
    $Ui.PiaUiStamp=Get-LauncherPiaUiStamp
}
function Test-LauncherPiaProtected {
    param($Screen,[string]$Location)
    return (Get-LauncherPiaColor $Screen) -ceq 'Green'
}
function Invoke-LauncherPiaNative {
    param([string]$Command,[datetime]$Deadline=[datetime]::MaxValue,[switch]$AllowUnacknowledged)
    Assert-PoolSetupTurn
    if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped during PIA setup.')}
    $seconds=[int]$Config.CommandTimeout
    if($Deadline -lt [datetime]::MaxValue){$seconds=[math]::Min($seconds,[math]::Ceiling(($Deadline-(Get-LauncherVpnTime)).TotalSeconds))}
    if($seconds -le 0){throw [TimeoutException]::new('PIA action timed out.')}
    $result=Invoke-NoRootNative @('adb','--index',"$InstanceIndex",'--command',$Command) $seconds
    $readerCommand=$Command -match 'app_process /system/bin PiaUi(?:\s|$)'
    $complete=$readerCommand -and ($result.Output -match '(?s)PIA_UI_BEGIN\s*<\?xml.*</hierarchy>\s*PIA_UI_END' -or $result.Output -match '(?m)^PIA_ACTION_OK\s*$' -or ($Command -match 'PiaUi confirm(?:\s|$)' -and $result.Output -match '(?m)^PIA_CONNECT_ABSENT\s*$') -or ($Command -match 'PiaUi public-ip(?:\s|$)' -and $result.Output -match '(?m)^PIA_PUBLIC_IP:[0-9.]+\s*$'))
    if($readerCommand -and $result.Output -match '(?m)^PIA_UI_UNAVAILABLE: ([^\r\n]{1,160})'){throw [TimeoutException]::new(('PIA element reader failed while '+$Matches[1]+'.'))}
    if(-not $result.Success -and -not $complete -and -not $AllowUnacknowledged){
        throw [TimeoutException]::new('PIA control or Android response was unavailable.')
    }
    return [string]$result.Output
}
function Initialize-LauncherPiaColorsNative {if('LauncherPiaColorPixels' -as [type]){return};$gate=[string]::Intern('Launcher.PiaColors');[Threading.Monitor]::Enter($gate);try{if(-not ('LauncherPiaColorPixels' -as [type])){Add-Type -ReferencedAssemblies @('System.dll','System.Drawing.dll') -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LauncherPiaColorPixels {
 [DllImport("user32.dll")]static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
 [DllImport("shcore.dll")]static extern int GetProcessDpiAwareness(IntPtr process,out int awareness);
 [DllImport("user32.dll")]static extern IntPtr MonitorFromWindow(IntPtr window,uint flags);
 [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)]struct MonitorInfo{public int Size;public WindowRect Monitor,Work;public uint Flags;[MarshalAs(UnmanagedType.ByValTStr,SizeConst=32)]public string Device;}
 [StructLayout(LayoutKind.Explicit,Size=220)]struct DisplayMode{[FieldOffset(68)]public ushort Size;[FieldOffset(172)]public uint Width;[FieldOffset(176)]public uint Height;}
 [DllImport("user32.dll",CharSet=CharSet.Unicode)]static extern bool GetMonitorInfo(IntPtr monitor,ref MonitorInfo info);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)]static extern bool EnumDisplaySettings(string device,int mode,ref DisplayMode info);
 sealed class CapturePixels:IDisposable{
  IntPtr previous;public bool Physical;
  public CapturePixels(){try{previous=SetThreadDpiAwarenessContext(new IntPtr(-4));if(previous==IntPtr.Zero)previous=SetThreadDpiAwarenessContext(new IntPtr(-3));Physical=previous!=IntPtr.Zero;}catch(EntryPointNotFoundException){}catch(DllNotFoundException){}}
  public void Dispose(){if(previous!=IntPtr.Zero)SetThreadDpiAwarenessContext(previous);}
 }
 static double LegacyCaptureScale(IntPtr window){
  try{
   int awareness;if(GetProcessDpiAwareness(new IntPtr(-1),out awareness)!=0||awareness!=0)return 1;
   var info=new MonitorInfo();info.Size=Marshal.SizeOf(typeof(MonitorInfo));if(!GetMonitorInfo(MonitorFromWindow(window,2),ref info))return 1;
   var mode=new DisplayMode();mode.Size=(ushort)Marshal.SizeOf(typeof(DisplayMode));if(!EnumDisplaySettings(info.Device,-1,ref mode)||info.Monitor.Right<=info.Monitor.Left||info.Monitor.Bottom<=info.Monitor.Top)return 1;
   double x=mode.Width/(double)(info.Monitor.Right-info.Monitor.Left),y=mode.Height/(double)(info.Monitor.Bottom-info.Monitor.Top);
   if(x>=1&&x<=5&&Math.Abs(x-y)<0.08)return x;
  }catch(EntryPointNotFoundException){}catch(DllNotFoundException){}
  return 1;
 }
 [StructLayout(LayoutKind.Sequential)]struct Point{public int X,Y;}
 [DllImport("user32.dll")]static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll")]static extern bool IsIconic(IntPtr h);
 [DllImport("user32.dll")]static extern bool IsWindow(IntPtr h);
 [DllImport("user32.dll")]static extern bool GetClientRect(IntPtr h,out WindowRect r);
 [DllImport("user32.dll",SetLastError=true)]static extern bool PrintWindow(IntPtr h,IntPtr dc,uint flags);
 [DllImport("user32.dll")]static extern bool RedrawWindow(IntPtr h,IntPtr rectangle,IntPtr region,uint flags);
 [DllImport("user32.dll")]static extern int MapWindowPoints(IntPtr from,IntPtr to,ref Point point,uint count);
 [DllImport("user32.dll")]static extern bool ShowWindowAsync(IntPtr h,int command);
 [StructLayout(LayoutKind.Sequential)]struct WindowRect{public int Left,Top,Right,Bottom;}
 static readonly object captureSync=new object();
 static readonly System.Collections.Generic.Dictionary<string,System.Threading.Tasks.Task<Result>> captures=new System.Collections.Generic.Dictionary<string,System.Threading.Tasks.Task<Result>>();
 [DllImport("user32.dll")]static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
 [DllImport("user32.dll")]static extern IntPtr GetAncestor(IntPtr h,uint flags);
 [DllImport("user32.dll")]static extern IntPtr WindowFromPhysicalPoint(Point p);
 [DllImport("user32.dll")]static extern IntPtr GetDC(IntPtr h);
 [DllImport("user32.dll")]static extern int ReleaseDC(IntPtr h,IntPtr dc);
 [DllImport("gdi32.dll")]static extern uint GetPixel(IntPtr dc,int x,int y);
 [DllImport("gdi32.dll")]static extern IntPtr CreateCompatibleDC(IntPtr dc);
 [DllImport("gdi32.dll")]static extern bool DeleteDC(IntPtr dc);
 [DllImport("gdi32.dll")]static extern IntPtr SelectObject(IntPtr dc,IntPtr obj);
 [DllImport("gdi32.dll")]static extern bool DeleteObject(IntPtr obj);
 [DllImport("gdi32.dll",SetLastError=true)]static extern bool BitBlt(IntPtr target,int x,int y,int width,int height,IntPtr source,int sx,int sy,uint mode);
 [StructLayout(LayoutKind.Sequential)]struct BitmapHeader{public uint Size;public int Width,Height;public ushort Planes,Bits;public uint Compression,ImageSize;public int Xppm,Yppm;public uint Used,Important;}
 [StructLayout(LayoutKind.Sequential)]struct BitmapInfo{public BitmapHeader Header;public uint Color;}
 [DllImport("gdi32.dll")]static extern IntPtr CreateDIBSection(IntPtr dc,ref BitmapInfo info,uint usage,out IntPtr bits,IntPtr section,uint offset);
 public sealed class Result{public string Color="Unknown",Detail="";public bool Visible;public int Width,Height,PowerX=-1,PowerY=-1,BarProbesMatched,BarProbesTotal,BackgroundProbesMatched,BackgroundProbesTotal;}
 static bool OwnsWindow(IntPtr handle,int pid){uint owner;return pid>0&&IsWindow(handle)&&GetWindowThreadProcessId(handle,out owner)!=0&&owner==(uint)pid;}
 static bool OwnsRenderer(IntPtr main,IntPtr renderer,int pid){return OwnsWindow(main,pid)&&IsWindow(renderer)&&(GetAncestor(renderer,2)==main||GetAncestor(renderer,3)==main);}
 public static bool IsMinimizedWindow(long main,int pid){return OwnsWindow(new IntPtr(main),pid)&&IsIconic(new IntPtr(main));}
 public static void PreserveMinimizedWindow(long main,int pid){var h=new IntPtr(main);if(OwnsWindow(h,pid)&&!IsIconic(h))ShowWindowAsync(h,7);}
 static System.Drawing.Bitmap PrintClient(IntPtr window,double pixelScale){return PrintClient(window,pixelScale,3);}
 static System.Drawing.Bitmap PrintClient(IntPtr window,double pixelScale,uint flags){
  WindowRect r;if(!GetClientRect(window,out r))throw new System.IO.IOException("Window client dimensions are unavailable.");
  int width=(int)Math.Round((r.Right-r.Left)*pixelScale),height=(int)Math.Round((r.Bottom-r.Top)*pixelScale);
  if(width<8||height<8||(long)width*height>16777216)throw new System.IO.IOException("Window client dimensions are invalid ("+width+"x"+height+").");
  var bitmap=new System.Drawing.Bitmap(width,height,System.Drawing.Imaging.PixelFormat.Format32bppArgb);
  try{
   using(var graphics=System.Drawing.Graphics.FromImage(bitmap)){
    graphics.Clear(System.Drawing.Color.Magenta);var dc=graphics.GetHdc();bool printed;int error;
    try{printed=PrintWindow(window,dc,flags);error=Marshal.GetLastWin32Error();}finally{graphics.ReleaseHdc(dc);}
    if(!printed)throw new System.IO.IOException("PrintWindow failed (Windows error "+error+")."+(error==5?" Run launcher and LDPlayer with matching administrator permissions.":""));
   }
   return bitmap;
  }catch{bitmap.Dispose();throw;}
 }
 static Result InspectWindowBitmap(System.Drawing.Bitmap bitmap,int left,int top,int width,int height,int androidWidth,int androidHeight,string detail){return InspectWindowBitmapCore(bitmap,left,top,width,height,androidWidth,androidHeight,detail,0);}
 static Result InspectMainWindowBitmap(System.Drawing.Bitmap bitmap,int rendererHeight,int androidWidth,int androidHeight,string detail){return InspectWindowBitmapCore(bitmap,0,0,bitmap.Width,bitmap.Height,androidWidth,androidHeight,detail,Math.Max(0,bitmap.Height-rendererHeight)+2);}
 static Result InspectWindowBitmapCore(System.Drawing.Bitmap bitmap,int left,int top,int width,int height,int androidWidth,int androidHeight,string detail,int windowChrome){
  if(left<0&&left>=-2){width+=left;left=0;}if(top<0&&top>=-2){height+=top;top=0;}
  if(left+width>bitmap.Width&&left+width-bitmap.Width<=2)width=bitmap.Width-left;
  if(top+height>bitmap.Height&&top+height-bitmap.Height<=2)height=bitmap.Height-top;
  if(width<8||height<8||left<0||top<0||left+width>bitmap.Width||top+height>bitmap.Height)throw new System.IO.IOException("Renderer bounds are outside the captured window client.");
  int oldLeft=left,oldTop=top,oldWidth=width,oldHeight=height;
  TrimCapturePadding(bitmap,ref left,ref top,ref width,ref height);
  int prefixLimit=Math.Max(height*22/100,windowChrome-Math.Max(0,top-oldTop));
  if(left!=oldLeft||top!=oldTop||width!=oldWidth||height!=oldHeight)detail+="; painted area "+left+","+top+" "+width+"x"+height;
  var result=new Result{Visible=true,Width=androidWidth,Height=androidHeight};
  int[] columns={46,50,54};int step=Math.Max(1,Math.Min(2,height/200)),limit=Math.Min(height-1,Math.Max(Math.Max(4,height*45/100),windowChrome+Math.Max(4,(height-windowChrome)*22/100)));
  int candidate=0,rows=0,matched=0,gaps=0,total=0;bool painted=false;
  for(int y=0;y<=limit;y+=step){
   int[] counts=new int[4];int padding=0;
   foreach(int x in columns){
    int rgb=bitmap.GetPixel(left+(width-1)*x/100,top+y).ToArgb()&0xffffff;int c=Classify(rgb),r=(rgb>>16)&255,g=(rgb>>8)&255,b=rgb&255;
    counts[c]++;total++;if(Painted(rgb))painted=true;
    int high=Math.Max(r,Math.Max(g,b)),low=Math.Min(r,Math.Min(g,b));if(high<55||rgb==0xff00ff||(high<=180&&high-low<=35))padding++;
   }
   int found=0;for(int c=1;c<=3;c++)if(counts[c]>=2)found=c;
   if(found==0){
    if(candidate==0&&padding>=2){gaps=0;continue;}
    if(candidate==0&&y<=prefixLimit){gaps=0;continue;}
    if(++gaps<=2)continue;break;
   }
   gaps=0;if(candidate!=found){candidate=found;rows=0;matched=0;}
   rows++;matched+=counts[found];
   if(rows>=2){
    result.Color=candidate==1?"Green":candidate==2?"Yellow":"Red";result.BarProbesMatched=matched;result.BarProbesTotal=6;
    result.Detail=detail+"; center PIA strip 46/50/54%, "+matched+"/6 matching color samples in two rows; "+total+" pixels checked";return result;
   }
  }
  if(!painted)throw new System.IO.IOException("Window capture returned blank or unpainted center pixels.");
  result.BarProbesMatched=matched;result.BarProbesTotal=total;result.Detail=detail+"; center PIA strip 46/50/54%: no two matching color rows ("+matched+"/"+total+" samples); center RGB at top/10%/20%: "+(bitmap.GetPixel(left+width/2,top).ToArgb()&0xffffff).ToString("X6")+"/"+(bitmap.GetPixel(left+width/2,top+height/10).ToArgb()&0xffffff).ToString("X6")+"/"+(bitmap.GetPixel(left+width/2,top+height/5).ToArgb()&0xffffff).ToString("X6");return result;
 }
 static bool Painted(int rgb){return rgb!=0&&rgb!=0xff00ff;}
 static bool PaintedRow(System.Drawing.Bitmap bitmap,int x,int y,int width){for(int i=0;i<=12;i++)if(Painted(bitmap.GetPixel(x+(width-1)*i/12,y).ToArgb()&0xffffff))return true;return false;}
 static bool PaintedColumn(System.Drawing.Bitmap bitmap,int x,int y,int height){for(int i=0;i<=12;i++)if(Painted(bitmap.GetPixel(x,y+(height-1)*i/12).ToArgb()&0xffffff))return true;return false;}
 static void TrimCapturePadding(System.Drawing.Bitmap bitmap,ref int left,ref int top,ref int width,ref int height){
  int right=left+width-1,bottom=top+height-1,x=left,y=top;
  while(y<=bottom&&!PaintedRow(bitmap,left,y,width))y++;
  if(y>bottom)return;
  while(bottom>y&&!PaintedRow(bitmap,left,bottom,width))bottom--;
  while(x<=right&&!PaintedColumn(bitmap,x,y,bottom-y+1))x++;
  while(right>x&&!PaintedColumn(bitmap,right,y,bottom-y+1))right--;
  if(right-x+1>=8&&bottom-y+1>=8){left=x;top=y;width=right-x+1;height=bottom-y+1;}
 }
 static Result CaptureFrames(IntPtr main,IntPtr renderer,int pid,int width,int height,int androidWidth,int androidHeight,double pixelScale,string detail){
   string rendererFailure="";Result result=null;
   try{using(var bitmap=PrintClient(renderer,pixelScale)){result=InspectWindowBitmap(bitmap,0,0,width,height,androidWidth,androidHeight,detail);}}catch(System.IO.IOException failure){rendererFailure=failure.Message;}
   if(result==null||result.Color=="Unknown"){
    if(!OwnsRenderer(main,renderer,pid))throw new System.IO.IOException("PIA emulator changed during capture.");
    var origin=new Point();MapWindowPoints(renderer,main,ref origin,1);origin.X=(int)Math.Round(origin.X*pixelScale);origin.Y=(int)Math.Round(origin.Y*pixelScale);
    try{using(var bitmap=PrintClient(main,pixelScale)){
     Result fallback=null;
     try{fallback=InspectWindowBitmap(bitmap,origin.X,origin.Y,width,height,androidWidth,androidHeight,detail+"; main-window renderer crop");}catch(System.IO.IOException){}
     if(fallback==null||fallback.Color=="Unknown"){var full=InspectMainWindowBitmap(bitmap,height,androidWidth,androidHeight,detail+"; main-window painted area");if(full.Color!="Unknown"||fallback==null)fallback=full;}
     if(fallback.Color!="Unknown"||result==null)result=fallback;
    }}
    catch(System.IO.IOException failure){rendererFailure+=" Main-window capture: "+failure.Message;}
   }
   if(result==null||result.Color=="Unknown"){
    if(!OwnsRenderer(main,renderer,pid))throw new System.IO.IOException("PIA emulator changed during capture.");
    try{using(var bitmap=PrintClient(main,pixelScale,1)){
     var origin=new Point();MapWindowPoints(renderer,main,ref origin,1);origin.X=(int)Math.Round(origin.X*pixelScale);origin.Y=(int)Math.Round(origin.Y*pixelScale);
     Result fallback=null;
     try{fallback=InspectWindowBitmap(bitmap,origin.X,origin.Y,width,height,androidWidth,androidHeight,detail+"; compatible main-window renderer crop");}catch(System.IO.IOException){}
     if(fallback==null||fallback.Color=="Unknown"){var full=InspectMainWindowBitmap(bitmap,height,androidWidth,androidHeight,detail+"; compatible main-window painted area");if(full.Color!="Unknown"||fallback==null)fallback=full;}
     if(fallback.Color!="Unknown"||result==null)result=fallback;
     else result.Detail+="; compatible capture also had no PIA bar";
    }}catch(System.IO.IOException failure){if(result==null)throw new System.IO.IOException("Renderer capture: "+rendererFailure+" Compatible capture: "+failure.Message);result.Detail+="; compatible capture unavailable: "+failure.Message;}
   }
   if(!OwnsRenderer(main,renderer,pid))throw new System.IO.IOException("PIA emulator changed during capture.");
   return result;
 }
 static Result CaptureWindow(long mainHandle,long renderHandle,int pid,int androidWidth,int androidHeight){
  using(var pixels=new CapturePixels()){
  var main=new IntPtr(mainHandle);var renderer=new IntPtr(renderHandle);
  if(!OwnsRenderer(main,renderer,pid))throw new System.IO.IOException("PIA renderer is not attached to the current emulator window (main="+mainHandle+", renderer="+renderHandle+", process="+pid+").");
  bool minimized=IsIconic(main);
  try{
   if(minimized){
    if(!ShowWindowAsync(main,4))throw new System.IO.IOException("Windows could not prepare the minimized emulator for capture.");
    for(int i=0;i<20&&IsIconic(main);i++)System.Threading.Thread.Sleep(20);
    if(IsIconic(main))throw new System.IO.IOException("The minimized emulator renderer is unavailable.");
    System.Threading.Thread.Sleep(80);
   }
   if(!OwnsRenderer(main,renderer,pid))throw new System.IO.IOException("PIA emulator closed during capture.");
   WindowRect r;if(!GetClientRect(renderer,out r))throw new System.IO.IOException("PIA renderer size is unavailable.");
   double pixelScale=pixels.Physical?1:LegacyCaptureScale(renderer);
   int width=(int)Math.Round((r.Right-r.Left)*pixelScale),height=(int)Math.Round((r.Bottom-r.Top)*pixelScale);
   if(width<8||height<8||(long)width*height>16777216||androidWidth<32||androidHeight<32)throw new System.IO.IOException("PIA renderer dimensions are invalid.");
   string detail=(minimized?"Emulator window capture; minimized state preserved":"Emulator window capture")+"; "+width+"x"+height+" physical pixels";
   Result result=null;string failure="";
   try{result=CaptureFrames(main,renderer,pid,width,height,androidWidth,androidHeight,pixelScale,detail);}catch(System.IO.IOException error){failure=error.Message;}
   if(result==null||result.Color=="Unknown"){
    if(!OwnsRenderer(main,renderer,pid))throw new System.IO.IOException("PIA emulator changed before repaint.");
    bool mainRequested=RedrawWindow(main,IntPtr.Zero,IntPtr.Zero,0x0083),rendererRequested=RedrawWindow(renderer,IntPtr.Zero,IntPtr.Zero,0x0083);
    if(mainRequested||rendererRequested){
     System.Threading.Thread.Sleep(80);
     try{var fresh=CaptureFrames(main,renderer,pid,width,height,androidWidth,androidHeight,pixelScale,detail+"; repaint retry");if(result==null||fresh.Color!="Unknown")result=fresh;else result.Detail+="; repaint retry also had no PIA bar";}
     catch(System.IO.IOException error){failure+=" Repaint capture: "+error.Message;}
    }else if(result!=null)result.Detail+="; window repaint request unavailable";
   }
   if(!OwnsRenderer(main,renderer,pid))throw new System.IO.IOException("PIA emulator changed during capture.");
   if(result==null)throw new System.IO.IOException(failure);
   return result;
  }finally{if(minimized&&OwnsWindow(main,pid))ShowWindowAsync(main,7);}
  }
 }
 public static Result ReadWindow(long main,long renderer,int pid,int width,int height,int milliseconds,string stop){
  if(!String.IsNullOrEmpty(stop)&&System.IO.File.Exists(stop))throw new OperationCanceledException("Stopped before PIA window capture.");
  string key=main+"|"+renderer+"|"+pid;System.Threading.Tasks.Task<Result> task;
  lock(captureSync){
   if(captures.TryGetValue(key,out task)&&!task.IsCompleted)throw new System.IO.IOException("A previous PIA window capture is still finishing.");
   if(task!=null&&task.IsFaulted){var ignored=task.Exception;}
   var finished=new System.Collections.Generic.List<string>();foreach(var item in captures)if(item.Value.IsCompleted){if(item.Value.IsFaulted){var ignored=item.Value.Exception;}finished.Add(item.Key);}foreach(string item in finished)captures.Remove(item);
   task=System.Threading.Tasks.Task.Run(delegate{return CaptureWindow(main,renderer,pid,width,height);});captures[key]=task;
  }
  var watch=System.Diagnostics.Stopwatch.StartNew();
  while(!task.IsCompleted){
   if(!String.IsNullOrEmpty(stop)&&System.IO.File.Exists(stop))throw new OperationCanceledException("Stopped during PIA window capture.");
   if(watch.ElapsedMilliseconds>=milliseconds)throw new System.IO.IOException("PIA window capture timed out.");
   System.Threading.Thread.Sleep(20);
  }
  if(task.IsFaulted)throw task.Exception.GetBaseException();return task.Result;
 }
 public static Result InspectPng(byte[] png){
  if(png!=null&&png.Length<128&&System.Text.Encoding.ASCII.GetString(png).Trim()=="PIA_NOT_FOREGROUND")return new Result{Detail="PIA is not the foreground Android app."};
  if(png==null||png.Length<24||png.Length>33554432||png[0]!=137||png[1]!=80||png[2]!=78||png[3]!=71||png[4]!=13||png[5]!=10||png[6]!=26||png[7]!=10)throw new System.IO.IOException("ADB did not return a valid PIA screenshot.");
  long w=((long)png[16]<<24)|((long)png[17]<<16)|((long)png[18]<<8)|png[19],h=((long)png[20]<<24)|((long)png[21]<<16)|((long)png[22]<<8)|png[23];
  if(w<32||h<32||w*h>16777216)throw new System.IO.IOException("ADB screenshot dimensions are invalid or exceed the size limit.");
  using(var stream=new System.IO.MemoryStream(png,false))using(var bitmap=new System.Drawing.Bitmap(stream)){
   return InspectWindowBitmap(bitmap,0,0,bitmap.Width,bitmap.Height,bitmap.Width,bitmap.Height,"PIA screenshot pattern");
  }
 }
 static int Pixel(IntPtr dc,IntPtr owner,int x,int y){var hit=WindowFromPhysicalPoint(new Point{X=x,Y=y});if(hit==IntPtr.Zero||GetAncestor(hit,2)!=owner)return -1;uint c=GetPixel(dc,x,y);return c==0xffffffff?-1:(int)(((c&255)<<16)|(c&0xff00)|((c>>16)&255));}
 public static Result ReadPower(long handle,int pid,int left,int top,int right,int bottom){
  var result=Read(handle,pid,left,top,right,bottom);if(!result.Visible||result.Color=="Unknown")return result;
  int wanted=result.Color=="Green"?1:result.Color=="Yellow"?2:3;
  var owner=new IntPtr(handle);var dc=GetDC(IntPtr.Zero);if(dc==IntPtr.Zero)return result;
  try{
   int width=right-left,height=bottom-top,shortSide=Math.Min(width,height),step=Math.Max(1,height/180);
   int minimum=Math.Max(6,(int)(shortSide*0.08)),maximum=(int)(shortSide*0.70);
   int first=-1,last=-1,maxWidth=0,centerSum=0,rows=0,best=0;
   for(int y=top+(int)(height*0.14);y<=top+(int)(height*0.55)+step;y+=step){
    int lo=-1,hi=-1;
    if(y<=top+(int)(height*0.55))for(int x=left+(int)(width*0.25);x<=left+(int)(width*0.75);x+=Math.Max(1,width/400)){
     int color=Pixel(dc,owner,x,y);if(color>=0&&Classify(color)==wanted){if(lo<0)lo=x;hi=x;}
    }
    int span=hi-lo;bool valid=lo>=0&&span>=minimum&&span<=maximum;
    if(valid){if(first<0)first=y;last=y;maxWidth=Math.Max(maxWidth,span);centerSum+=(lo+hi)/2;rows++;}
    if(!valid&&first>=0&&y-last>3*step){
     int tall=last-first;
     if(rows>=4&&tall>=maxWidth*0.45&&tall<=maxWidth*1.65&&tall>best){result.PowerX=centerSum/rows;result.PowerY=(first+last)/2;best=tall;}
     first=-1;last=-1;maxWidth=0;centerSum=0;rows=0;
    }
   }
   if(first>=0){int tall=last-first;if(rows>=4&&tall>=maxWidth*0.45&&tall<=maxWidth*1.65&&tall>best){result.PowerX=centerSum/rows;result.PowerY=(first+last)/2;}}
   return result;
  }finally{ReleaseDC(IntPtr.Zero,dc);}
 }
 public static int Classify(int rgb){int r=(rgb>>16)&255,g=(rgb>>8)&255,b=rgb&255;if(g>=85&&g>=r*1.18&&g>=b*1.18&&g-Math.Min(r,b)>=40)return 1;if(r>=135&&g>=90&&b<=120&&g>=r*0.52&&r>=g*0.85&&Math.Min(r,g)-b>=40)return 2;if(r>=120&&r>=g*1.35&&r>=b*1.35&&r-Math.Max(g,b)>=40)return 3;return 0;}
 public static string Detect(int[] samples,int columns){
  if(columns<10||samples==null||samples.Length%columns!=0)return "Unknown";
  int found=0,previous=0,run=0;
  for(int row=0;row<samples.Length/columns;row++){
   int[] counts=new int[4];for(int x=0;x<columns;x++)counts[Classify(samples[row*columns+x])]++;
   int color=0;for(int i=1;i<=3;i++)if(counts[i]>=Math.Ceiling(columns*0.70))color=i;
   run=color!=0&&color==previous?run+1:1;previous=color;
   if(color!=0&&run>=3){if(found!=0&&found!=color)return "Unknown";found=color;}
  }
  return found==1?"Green":found==2?"Yellow":found==3?"Red":"Unknown";
 }
 public static Result Read(long handle,int pid,int left,int top,int right,int bottom){
  var result=new Result();var h=new IntPtr(handle);uint owner;
  if(!IsWindowVisible(h)||IsIconic(h)||GetWindowThreadProcessId(h,out owner)==0||owner!=pid){result.Detail="Emulator window is hidden, minimized or changed.";return result;}
  if(right-left<60||bottom-top<60){result.Detail="Emulator view is too small.";return result;}
  IntPtr dc=GetDC(IntPtr.Zero);if(dc==IntPtr.Zero){result.Detail="Windows could not read the screen.";return result;}
  IntPtr memory=IntPtr.Zero,bitmap=IntPtr.Zero,previous=IntPtr.Zero,bits=IntPtr.Zero;
  try{
   int width=right-left,barHeight=Math.Min(bottom-top,Math.Max(8,(bottom-top)/5)+1);
   memory=CreateCompatibleDC(dc);var info=new BitmapInfo();info.Header.Size=40;info.Header.Width=width;info.Header.Height=-barHeight;info.Header.Planes=1;info.Header.Bits=32;
   bitmap=CreateDIBSection(dc,ref info,0,out bits,IntPtr.Zero,0);
   if(memory==IntPtr.Zero||bitmap==IntPtr.Zero||bits==IntPtr.Zero){result.Detail="Windows could not prepare the top-bar capture.";return result;}
   previous=SelectObject(memory,bitmap);
   if(!BitBlt(memory,0,0,width,barHeight,dc,left,top,0x40cc0020)){result.Detail="Windows top-bar capture failed ("+Marshal.GetLastWin32Error()+").";return result;}
   int columns=21,rows=32,visible=0;int[] samples=new int[columns*rows];
   for(int y=0;y<rows;y++)for(int x=0;x<columns;x++){
    int px=left+(int)((right-left-1)*(0.10+x*0.80/(columns-1))),py=top+Math.Min(bottom-top-1,y*Math.Max(8,(bottom-top)/5)/(rows-1));
    var hit=WindowFromPhysicalPoint(new Point{X=px,Y=py});
    if(hit==IntPtr.Zero||GetAncestor(hit,2)!=h)continue;
    samples[y*columns+x]=Marshal.ReadInt32(bits,((py-top)*width+px-left)*4)&0xffffff;visible++;
   }
   result.Visible=visible>=columns*rows*0.70;result.Color=result.Visible?Detect(samples,columns):"Unknown";
   result.Detail=result.Visible?"Windows top-bar pixels":"PIA bar visibility could not be confirmed ("+visible+"/"+(columns*rows)+" samples belong to this window).";return result;
  }finally{if(previous!=IntPtr.Zero&&memory!=IntPtr.Zero)SelectObject(memory,previous);if(bitmap!=IntPtr.Zero)DeleteObject(bitmap);if(memory!=IntPtr.Zero)DeleteDC(memory);ReleaseDC(IntPtr.Zero,dc);}
 }
}

'@}}finally{[Threading.Monitor]::Exit($gate)}}
function Initialize-LauncherPiaGroups {
    param($Settings=$Config,[switch]$RequireSelection,[switch]$CachedOnly,[switch]$Refresh)
    $Settings.PiaServerGroup=ConvertTo-LauncherPiaPoolSelection ([string]$Settings.PiaServerGroup)
    $cache=Read-LauncherPiaGroups $Settings
    if(-not $CachedOnly){
        $inventory=Get-BootInventory $Settings
        $running=@($inventory.Values|Where-Object{$_.ProcessId -gt 0 -or $_.AndroidStarted -or $_.UiProcessId -gt 0 -or $_.VmProcessId -gt 0}).Count -gt 0
    }else{$running=$true}
    if($Refresh -and $running){throw 'Close every LDPlayer instance before refreshing PIA server groups.'}
    if(-not $CachedOnly -and -not $running){
        Assert-LauncherPiaEmulatorsClosed $Settings
        $source=Join-Path $Settings.LdPlayerInstallPath 'vms\leidian0\data.vmdk'
        if(-not [IO.File]::Exists($source)){throw 'LDPlayer 0 data.vmdk is missing. PIA server groups cannot be cached.'}
        $stamp=Get-Item -LiteralPath $source
        if($Refresh -or -not $cache -or [long]$cache.SourceLength -ne $stamp.Length -or [long]$cache.SourceTicks -ne $stamp.LastWriteTimeUtc.Ticks){
            $groups=@(ConvertTo-LauncherPiaGroups (Read-LauncherPiaPreferences $source))
                Assert-LauncherPiaEmulatorsClosed $Settings
                $after=Get-Item -LiteralPath $source
                if($stamp.Length -ne $after.Length -or $stamp.LastWriteTimeUtc.Ticks -ne $after.LastWriteTimeUtc.Ticks){throw 'LDPlayer 0 changed while reading PIA locations. The server cache was kept unchanged.'}
                $cache=[pscustomobject]@{Version=2;SourcePath=[IO.Path]::GetFullPath($source);SourceLength=$stamp.Length;SourceTicks=$stamp.LastWriteTimeUtc.Ticks;SavedUtc=[datetime]::UtcNow.ToString('o');Groups=$groups}
                $path=Get-LauncherPiaCachePath $Settings
                Write-ReplacementTextFile $path ($cache|ConvertTo-Json -Depth 8) ([IO.Path]::GetDirectoryName($path))
            $cache=Read-LauncherPiaGroups $Settings
        }
    }
    if(-not $cache){throw 'No valid PIA server-group cache. Close every instance, then press Refresh beside the PIA group.'}
    if($RequireSelection){
        $keys=@(Get-LauncherPiaPoolKeys ([string]$Settings.PiaServerGroup) $cache.Groups)
        $selected=@($cache.Groups|Where-Object{$keys -ccontains [string]$_.Country})
        if(-not $keys.Count -or $selected.Count -ne $keys.Count){throw 'Check at least one cached PIA country group beside the emulator group before starting.'}
        $locations=@($selected|ForEach-Object{$_.Locations}|Where-Object{-not $_.Offline})
        if(-not $locations.Count){throw 'The checked PIA groups have no available locations.'}
        $Settings.PiaLocations=$locations
        $Settings.PiaAllLocations=@($cache.Groups|ForEach-Object{$_.Locations})
    }
    return $cache
}
function Set-LauncherPiaAssumedReady {
    $script:PiaAssumedBoot=$script:AppDataBootIdentity;$script:VpnVerifiedBoot=$script:AppDataBootIdentity;$script:PiaVerifiedGroup=$Config.PiaServerGroup
    $script:VpnConnectionFailureCount=0;$script:PiaRecoveryPending=$false;$script:PiaRejected=@{};$script:PiaPendingProtected=$null
    Write-FlowStatus 'A game app is running. PIA setup is treated as already checked.' -Key PiaAssumed -Emulator
}
function Test-LauncherPiaText {
    param($Screen,[string]$Text)
    foreach($node in @(Get-LauncherPiaNodes $Screen)){if($node.GetAttribute('text').Trim() -ceq $Text){return $true}}
    return $false
}
function Reject-LauncherPiaLocation {
    param([string]$Location)
    if(Read-LauncherPiaAssignment){return}
    Reject-LauncherUnassignedPiaLocation $Location
}






function Get-LauncherVpnTime {return [datetime]::UtcNow}



function Test-LauncherServerGroupId {
    param($Settings,[int]$Id)
    if($Id -le 0 -or $Settings.ExcludedLdPlayerIds -contains $Id){return $false}
    return (-not $Settings.LauncherServerGroup -or $Settings.LauncherGroupIds -contains $Id)
}
function Get-LauncherBatchNativeListing {
    param($Settings)
    $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=$Settings.LdConsolePath;$info.Arguments='list2';$info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
    $process=[Diagnostics.Process]::new();$process.StartInfo=$info
    try{
        if(-not $process.Start()){throw 'Could not read the emulator list.'}
        $stdout=$process.StandardOutput.ReadToEndAsync();$stderr=$process.StandardError.ReadToEndAsync()
        if(-not $process.WaitForExit(5000)){throw 'Emulator list took too long; group selection will retry.'}
        if(-not [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($stdout,$stderr),1000) -or $process.ExitCode -ne 0){throw 'Could not read the emulator list.'}
        if($stdout.Result -notmatch '(?m)^\d+,[^\r\n]*,'){throw 'LDPlayer returned no usable emulator list.'}
        return $stdout.Result
    }finally{try{if(-not $process.HasExited){$process.Kill()}}catch{};$process.Dispose()}
}
function New-LauncherServerGroupControl {
    $selector=New-Object Windows.Forms.ComboBox
    $selector.DropDownStyle='DropDownList';$selector.Size=[Drawing.Size]::new(150,30);$selector.Margin=[Windows.Forms.Padding]::new(0,9,8,4)
    $selector.AccessibleName='Emulator batch';$selector.Items.Add('All emulators')|Out-Null;$selector.SelectedIndex=0
    $selector.Add_SelectionChangeCommitted({$Ui.PendingEmulatorGroup=$null;Save-LauncherLaunchChoices})
    return $selector
}
function Assert-LauncherGroupServerLink {
    param([string]$Link,[switch]$Required)
    if([string]::IsNullOrWhiteSpace($Link)){if($Required){throw 'Enter a group server link before starting a selected group.'};return}
    $uri=$null
    if(-not [Uri]::TryCreate($Link,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -ne 'https' -or $Link -match '[\r\n]'){throw 'The group server link must be one complete https link.'}
}
function Get-LauncherBatchAssignments {
    param($Settings)
    $size=0;if(-not [int]::TryParse([string]$Settings.EmulatorsPerServerLink,[ref]$size) -or $size -lt 1 -or $size -gt 1000){throw 'EmulatorsPerServerLink must be between 1 and 1000.'}
    $all=$Settings.Clone();$all.LauncherServerGroup=0;$i=0
    foreach($id in @(Get-SelectedLdPlayerIds $all|Sort-Object -Unique)){[pscustomobject]@{InstanceId=[int]$id;GroupNumber=(1+[int][math]::Floor($i/[double]$size))};$i++}
}
function Set-LauncherBatchInventoryError {
    param([string]$Message)
    $Ui.BatchInventoryError=$Message
    if($Ui.BatchInventoryReportedError -cne $Message){
        $Ui.BatchInventoryReportedError=$Message
        Add-LauncherUiLog ('Emulator groups could not load: '+$Message+"`r`n")
    }
}
function Initialize-LauncherServerGroup {
    param($Settings,[string]$Selection=$env:LAUNCHER_SERVER_LINK_GROUP)
    if([string]::IsNullOrWhiteSpace($Selection) -or $Selection -eq '0'){return}
    $number=0;if(-not [int]::TryParse($Selection,[ref]$number) -or $number -lt 1){throw 'Choose an emulator group or All emulators.'}
    Assert-LauncherGroupServerLink ([string]$Settings.GroupServerLink) -Required
    $rows=@(Get-LauncherBatchAssignments $Settings|Where-Object GroupNumber -eq $number);if(-not $rows.Count){throw "Group $number has no included emulators."}
    $Settings.LauncherGroupIds=@($rows|ForEach-Object{[int]$_.InstanceId});$Settings.LauncherGroupOrigins=$Settings.LauncherGroupIds;$Settings.LauncherServerGroup=$number;$Settings.LdPlayerIds=$Settings.LauncherGroupIds
    Write-Host ("Group $number : "+($Settings.LauncherGroupIds -join ', ')+'.')
}
function Get-LauncherBatchUiSettings {
    $overrides=@{}
    foreach($row in $Ui.Settings.Rows){if($row.Tag -in @('LdPlayerInstallPath','LdConsolePath','ExcludedLdPlayerIds','EmulatorsPerServerLink','GamePackages')){$overrides[[string]$row.Tag]=[string]$row.Cells[1].Value}}
    $settings=Get-LauncherWindowLayoutSettings $Ui.ConfigPath $overrides
    $values=Read-LauncherUiConfig $Ui.ConfigPath
    $settings.EmulatorsPerServerLink=if($overrides.ContainsKey('EmulatorsPerServerLink')){$overrides.EmulatorsPerServerLink}else{$values.EmulatorsPerServerLink}
    $packages=if($overrides.ContainsKey('GamePackages')){$overrides.GamePackages}else{$values.GamePackages}
    $settings.GamePackages=@(([string]$packages -split ',')|ForEach-Object{$_.Trim()}|Where-Object{$_}|Select-Object -Unique)
    if(-not $settings.GamePackages.Count -or @($settings.GamePackages|Where-Object{$_ -notmatch '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$'}).Count){throw 'Check the game app packages in Settings before choosing an emulator group.'}
    $hash=[Security.Cryptography.SHA256]::Create()
    try{$digest=[BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes([IO.Path]::GetFullPath($settings.LdPlayerInstallPath).ToLowerInvariant()))).Replace('-','').Substring(0,24)}finally{$hash.Dispose()}
    $settings.RestoreStateDirectory=Join-Path (Get-LauncherConfigRoot $Ui.ConfigPath) ('restore\'+$digest)
    return $settings
}
function Get-AllLauncherPendingInstanceRestorations {
    param($Settings)
    $folder=(Get-LauncherRecoveryPaths $Settings).State
    if(-not [IO.Directory]::Exists($folder)){return @()}
    foreach($file in Get-ChildItem -LiteralPath $folder -Filter 'instance-restoration-*.json' -File){if($file.BaseName -notmatch '^instance-restoration-(\d+)$'){continue};$id=[int]$Matches[1];if($id -le 0 -or $Settings.ExcludedLdPlayerIds -contains $id){continue};$entry=Read-PendingInstanceRestoration $Settings $id;if($entry){[pscustomobject]@{Id=$id;OldId=$id;NewId=$id;Phase=$entry.Phase}}}
}
function Update-LauncherServerGroupChoices {
    if(-not $Ui.ServerGroup -or -not $Ui.ServerGroup.Enabled){return}
    Update-LauncherBatchInventory
    $selected=[int]$Ui.ServerGroup.SelectedIndex
    $choices=@('All emulators')+@(for($i=1;$i -le [int]$Ui.BatchGroupCount;$i++){"Group $i"})
    if(($choices -join '|') -ceq (($Ui.ServerGroup.Items|ForEach-Object{[string]$_}) -join '|')){Restore-LauncherEmulatorGroupChoice;return}
    $Ui.ServerGroup.BeginUpdate()
    try{$Ui.ServerGroup.Items.Clear();$Ui.ServerGroup.Items.AddRange([object[]]$choices);$Ui.ServerGroup.SelectedIndex=if($selected -ge 0 -and $selected -lt $choices.Count){$selected}else{0}}
    finally{$Ui.ServerGroup.EndUpdate()}
    Restore-LauncherEmulatorGroupChoice
}
function Get-LauncherGroupWindowLayoutPlan {
    param([object[]]$Windows,$WorkArea,[int[]]$GroupIds=@())
    if(-not $Windows.Count){return @()}
    $ids=if($GroupIds.Count){@($GroupIds|Sort-Object -Unique)}else{@($Windows|ForEach-Object{[int]$_.Id}|Sort-Object -Unique)}
    $visible=@{};foreach($window in $Windows){$visible[[int]$window.Id]=$window}
    $rows=[math]::Min(2,$ids.Count)
    $topCount=[int][math]::Ceiling($ids.Count/2.0);$index=0
    if($WorkArea.Width -le 0 -or $WorkArea.Height -le 0){throw 'The available screen size is unavailable.'}
    $width=[math]::Max(1,[int][math]::Floor($WorkArea.Width/[double]$topCount))
    $height=[math]::Max(1,[int][math]::Floor($WorkArea.Height/[double]$rows))
    for($row=0;$row -lt $rows;$row++){
        $count=if($row -eq 0){$topCount}else{$ids.Count-$topCount}
        $top=$row*$height
        for($column=0;$column -lt $count;$column++){
            $id=[int]$ids[$index++];$left=$column*$width
            if(-not $visible.ContainsKey($id)){continue};$window=$visible[$id]
            [pscustomobject]@{Columns=$topCount;Id=[int]$window.Id;Handle=$window.Handle;ProcessId=$window.ProcessId;X=([int]$WorkArea.Left+$left);Y=([int]$WorkArea.Top+$top);Width=$width;Height=$height}
        }
    }
}
function Get-AllLauncherServerAssignments {
    param($Settings)
    if(Test-LauncherPlaceIdJoin $Settings){
        $link=Get-LauncherPlaceIdLink $Settings
        foreach($id in @($Settings.LdPlayerIds|Where-Object{$_ -gt 0 -and $Settings.ExcludedLdPlayerIds -notcontains $_}|Sort-Object -Unique)){[pscustomobject]@{InstanceId=[int]$id;ServerLink=$link;LinkNumber=0}}
        return
    }
    $i=0;foreach($id in @($Settings.LdPlayerIds|Where-Object{$Settings.ExcludedLdPlayerIds -notcontains $_ -and $_ -gt 0}|Sort-Object -Unique)){$index=[int][math]::Floor($i/[double]$Settings.EmulatorsPerServerLink);$i++;if($index -ge $Settings.ServerLinks.Count){Write-Host "LDPlayer $id skipped: add another server link.";continue};[pscustomobject]@{InstanceId=$id;ServerLink=$Settings.ServerLinks[$index];LinkNumber=($index+1)}}
}
function Update-LauncherBatchInventory {
    if($Ui.BatchInventoryTask){
        $task=$Ui.BatchInventoryTask
        if(-not $task.Handle.IsCompleted){return}
        try{
            $entries=@($task.Worker.EndInvoke($task.Handle));if($task.Worker.HadErrors){throw $task.Worker.Streams.Error[0]}
            $Ui.BatchGroupCount=if($entries.Count){[int]($entries|Measure-Object GroupNumber -Maximum).Maximum}else{0}
            $Ui.BatchInventoryError=''
            $Ui.BatchInventoryReportedError=''
        }catch{Set-LauncherBatchInventoryError $_.Exception.GetBaseException().Message}
        finally{$task.Worker.Dispose();$Ui.BatchInventoryTask=$null}
    }
    try{$settings=Get-LauncherBatchUiSettings}catch{Set-LauncherBatchInventoryError $_.Exception.GetBaseException().Message;return}
    $fingerprint=$settings|ConvertTo-Json -Compress
    if($fingerprint -ceq $Ui.BatchInventoryFingerprint -and [datetime]::UtcNow -lt $Ui.NextBatchInventory){return}
    $Ui.BatchInventoryFingerprint=$fingerprint;$Ui.NextBatchInventory=[datetime]::UtcNow.AddSeconds(15)
    $names=@('Get-LauncherBatchAssignments','Get-LauncherBatchNativeListing','Get-SelectedLdPlayerIds','Test-LauncherServerGroupId','Get-LauncherBackedUpIds','Get-DiskBackupEntry','Get-LauncherSessionFileNames','Get-LauncherSessionRelativePath','Get-LauncherSessionBackupFilePlan','Test-LauncherExpandedSessionBackup','Test-LauncherCurrentSessionBackup','Test-LauncherSessionAssetPath','Get-LauncherSessionAssetPattern','Assert-LauncherSessionRelativePath','Get-LauncherSessionCoreBackupPath','Test-LauncherNativeBackup','Assert-LauncherNativeArchive','Get-LauncherNativeArchiveTool','Invoke-LauncherOfflineTool','ConvertTo-NativeArgument','Get-DiskBackupRoot','Get-LauncherConfigRoot','Assert-LauncherManagedPath')
    $definitions=foreach($name in $names){'function '+$name+" {`n"+(Get-Command $name -CommandType Function).Definition+"`n}"}
    $worker=[Management.Automation.PowerShell]::Create()
    try{
        $code='param($Definitions,$Settings) $ErrorActionPreference="Stop"; . ([scriptblock]::Create($Definitions)); function Invoke-Ld {param($Arguments) Get-LauncherBatchNativeListing $Settings}; Get-LauncherBatchAssignments $Settings'
        $null=$worker.AddScript($code).AddArgument(($definitions -join "`n")).AddArgument($settings)
        $Ui.BatchInventoryTask=@{Worker=$worker;Handle=$worker.BeginInvoke()}
    }catch{$worker.Dispose();Set-LauncherBatchInventoryError $_.Exception.GetBaseException().Message}
}
function Get-LauncherConfigRoot {
    param([string]$Path)
    $parent=[IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($Path))
    if([IO.Path]::GetFileName($parent) -ieq 'config' -and [IO.Path]::GetFileName($Path) -ieq 'config.ini'){return [IO.Path]::GetDirectoryName($parent)}
    return $parent
}

function Get-LauncherConfigPath {
    param([string]$Directory)
    $root=[IO.Path]::GetFullPath($Directory);$folder=Join-Path $root 'config';$target=Join-Path $folder 'config.ini';$legacy=Join-Path $root 'config.ini'
    if(-not [IO.File]::Exists($target) -and [IO.File]::Exists($legacy)){
        $null=[IO.Directory]::CreateDirectory($folder);[IO.File]::Move($legacy,$target)
    }
    if(-not [IO.File]::Exists($target)){
        $null=[IO.Directory]::CreateDirectory($folder);$defaults=Get-LauncherDefaultConfigValues
        $lines=@(foreach($key in @($defaults.Keys|Sort-Object)){[string]$key+'='+[string]$defaults[$key]})
        Write-ReplacementTextFile $target (($lines -join "`r`n")+"`r`n") $folder
    }
    Update-LauncherConfigFormat $target
    return $target
}

function Test-LauncherLdConfigBlank {
    param([AllowNull()][string]$Text)
    return ($Text -notmatch '[^\s\x00\uFEFF\u200B\u2060]')
}

function Read-LauncherLdConfigObject {
    param([string]$Path,[switch]$AllowEmpty)
    $text=[IO.File]::ReadAllText($Path)
    if(Test-LauncherLdConfigBlank $text){
        if($AllowEmpty){return [pscustomobject]@{}}
        throw "LDPlayer settings file is empty: $Path"
    }
    if(-not $text.TrimStart().StartsWith('{')){throw "LDPlayer settings must be a JSON object: $Path"}
    try{$value=ConvertFrom-Json $text -ErrorAction Stop}
    catch{throw "Invalid JSON in LDPlayer settings file: $Path. Fix or restore this file, then start again."}
    if($null -eq $value -or $value -is [array] -or $value -isnot [pscustomobject]){throw "LDPlayer settings must be a JSON object: $Path"}
    return $value
}

function Read-LauncherLdConfigTemplate {
    param($Settings,[ValidateSet('leidian0.config','leidians.config','leidian0-template-1.config','leidian0-template-2.config','leidians-template-1.config','leidians-template-2.config')][string]$Name)
    $legacy=$Name -replace '-template-[12](?=\.config$)',''
    if($Name -in @('leidian0.config','leidians.config')){$Name=$Name.Replace('.config','-template-1.config')}
    $folder=Join-Path (Get-LauncherConfigRoot $Settings.ConfigFilePath) 'config';$path=Join-Path $folder $Name
    if(-not [IO.File]::Exists($path)){
        $null=[IO.Directory]::CreateDirectory($folder)
        $legacyPath=Join-Path $folder $legacy
        $defaults=if($Name -like '*-template-1.config' -and [IO.File]::Exists($legacyPath)){[IO.File]::ReadAllText($legacyPath)}else{Get-LauncherLdConfigDefaults $Name}
        $null=ConvertFrom-Json $defaults
        Write-ReplacementTextFile $path $defaults $folder
    }
    $value=Read-LauncherLdConfigObject $path
    if(-not $value -or $value -is [array] -or $value -is [string] -or -not @($value.PSObject.Properties).Count){throw "Invalid LDPlayer settings template: $Name"}
    return $value
}

function Set-LauncherLdConfigFile {
    param([string]$Path,$Value)
    $text=$Value|ConvertTo-Json -Depth 40
    $old=if([IO.File]::Exists($Path)){[IO.File]::ReadAllText($Path)}else{''}
    if($old -ceq $text){return}
    $temporary=$Path+'.launcher-'+[guid]::NewGuid().ToString('N')+'.tmp'
    try{
        [IO.File]::WriteAllText($temporary,$text,[Text.UTF8Encoding]::new($false))
        $null=ConvertFrom-Json ([IO.File]::ReadAllText($temporary))
        if([IO.File]::Exists($Path)){[IO.File]::Replace($temporary,$Path,[NullString]::Value)}else{[IO.File]::Move($temporary,$Path)}
        if([IO.File]::ReadAllText($Path) -cne $text){throw 'LDPlayer settings update did not verify.'}
    }finally{if([IO.File]::Exists($temporary)){[IO.File]::Delete($temporary)}}
}

function Apply-LauncherBackupConfig {
    param($Settings,[int]$Id)
    if($Id -le 0){throw 'Backup settings cannot be applied to template 0.'}
    Apply-LauncherInstanceConfig $Settings $Id 'leidian0-template-1.config' -BeforeBackup
}

function Assert-LauncherInstanceConfigClosed {
    param($Settings,[int]$Id,[switch]$InventoryOnly)
    $inventory=Get-BootInventory $Settings
    if(-not $inventory.ContainsKey($Id)){throw "LDPlayer $Id is missing. Its settings were not changed."}
    $entry=$inventory[$Id]
    if($entry.ProcessId -gt 0 -or $entry.AndroidStarted -or $entry.UiProcessId -gt 0 -or $entry.VmProcessId -gt 0){throw "LDPlayer $Id must finish closing before its launch settings can change."}
    if(-not $InventoryOnly -and $Id -gt 0 -and @(Get-InstanceRestorationHostProcesses -Settings $Settings -OldId $Id -Inventory $inventory).Count){throw "LDPlayer $Id still has a background process. Its launch settings were not changed."}
}

function Apply-LauncherLaunchConfig {
    param($Settings=$Config,[int]$Id=$InstanceIndex)
    $set=if($Settings.LauncherVpnOnly){1}elseif($Settings.LauncherServerGroup){2}else{1}
    Apply-LauncherInstanceConfig $Settings $Id "leidian0-template-$set.config"
}

function Apply-LauncherStartupLdConfig {
    param($Settings=$Config)
    Apply-LauncherGlobalLdConfig $Settings
    $inventory=Get-BootInventory $Settings
    if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while applying startup settings.')}
    $entry=$inventory[0]
    if(-not $entry -or -not [IO.File]::Exists((Join-Path $Settings.LdPlayerInstallPath 'vms\config\leidian0.config'))){return}
    if($entry.ProcessId -gt 0 -or $entry.AndroidStarted -or $entry.UiProcessId -gt 0 -or $entry.VmProcessId -gt 0){Write-Host 'LDPlayer 0 settings unchanged: template emulator is running.';return}
    Apply-LauncherInstanceConfig $Settings 0 'leidian0-template-1.config' -AtStartup
    Write-Host 'LDPlayer 0 startup settings: leidian0-template-1.config applied.'
}

function Apply-LauncherInstanceConfig {
    param($Settings,[int]$Id,[string]$Name,[switch]$BeforeBackup,[switch]$AtStartup)
    if($Id -lt 0){throw 'Invalid emulator ID for settings.'}
    if($BeforeBackup){Assert-LauncherBackupInstanceClosed $Settings $Id}else{Assert-LauncherInstanceConfigClosed $Settings $Id}
    $template=Read-LauncherLdConfigTemplate $Settings $Name
    $path=Join-Path $Settings.LdPlayerInstallPath "vms\config\leidian$Id.config"
    $current=Read-LauncherLdConfigObject $path
    foreach($property in $template.PSObject.Properties){
        $key=$property.Name
        if($key -match '^(?:propertySettings\.|statusSettings\.(?:playerName|shared)|basicSettings\.(?:isForstStart|standaloneSysVmdk)$)'){continue}
        $value=$property.Value
        if($value -is [string]){$value=$value -replace '(?i)leidian0(?=[\\/."\s]|$)',("leidian$Id")}
        $current|Add-Member NoteProperty $key $value -Force
    }
    $current|Add-Member NoteProperty 'basicSettings.rootMode' $false -Force
    $current|Add-Member NoteProperty 'basicSettings.autoRun' $false -Force
    if($BeforeBackup){Assert-LauncherBackupInstanceClosed $Settings $Id}else{Assert-LauncherInstanceConfigClosed $Settings $Id -InventoryOnly}
    Set-LauncherLdConfigFile $path $current
    $phase=if($BeforeBackup){'backup'}else{'launch'}
    if(-not $AtStartup){Write-Host "LDPlayer $Id settings: $Name applied before $phase."}
}

function Get-LauncherManagerDirectories {
    param($Settings)
    $install=[IO.Path]::GetFullPath($Settings.LdPlayerInstallPath).TrimEnd('\','/')
    $candidates=@($install,(Join-Path ([IO.Path]::GetDirectoryName($install)) 'ldmutiplayer'),(Join-Path ([IO.Path]::GetDirectoryName($install)) 'ldmultiplayer'))
    foreach($process in @(Get-Process -Name dnmultiplayer,dnmultiplayerex,ldmultiplayer -ErrorAction SilentlyContinue)){
        try{if(-not $process.Path){throw 'Cannot verify the Multi-instance Manager installation path.'};$candidates+=[IO.Path]::GetDirectoryName($process.Path)}finally{$process.Dispose()}
    }
    foreach($folder in @($candidates|Sort-Object -Unique)){
        if([IO.Path]::GetFullPath($folder).TrimEnd('\','/') -ieq $install){$folder;continue}
        $mapping=Join-Path $folder 'pathconfig.ini'
        if(-not [IO.File]::Exists($mapping)){continue}
        foreach($line in [IO.File]::ReadAllLines($mapping)){
            if($line -match '^\s*player9\s*=\s*(.+?)\s*$'){
                $player=[Environment]::ExpandEnvironmentVariables($Matches[1].Trim('"'))
                if([IO.Path]::GetFullPath($player).TrimEnd('\','/') -ieq $install){$folder}
                break
            }
        }
    }
}

function Close-LauncherMultiInstanceManagers {
    param([string[]]$Directories)
    $deadline=[datetime]::UtcNow.AddSeconds(10);$reported=$false
    do{
        $pending=0
        foreach($process in @(Get-Process -Name dnmultiplayer,dnmultiplayerex,ldmultiplayer -ErrorAction SilentlyContinue)){
            try{
                if(-not $process.Path){throw 'Cannot verify the Multi-instance Manager installation path. Global settings were not applied.'}
                $folder=[IO.Path]::GetDirectoryName($process.Path)
                if($Directories -inotcontains $folder){continue}
                $pending++
                if(-not $reported){Write-Host 'Closing Multi-instance Manager before applying global settings...';$reported=$true}
                $null=$process.CloseMainWindow()
            }finally{$process.Dispose()}
        }
        if(-not $pending){return}
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while closing Multi-instance Manager.')}
        Start-Sleep -Milliseconds 250
    }while([datetime]::UtcNow -lt $deadline)
    throw 'Multi-instance Manager has not closed. Global settings were not changed; close the manager and start the tool again.'
}

function Apply-LauncherGlobalLdConfig {
    param($Settings=$Config)
    $inventory=Get-BootInventory $Settings
    if(@($inventory.Values|Where-Object{$_.ProcessId -gt 0 -or $_.AndroidStarted -or $_.UiProcessId -gt 0 -or $_.VmProcessId -gt 0}).Count){Write-Host 'Global LDPlayer settings unchanged: an emulator is running.';return}
    Assert-AllBackupEmulatorsClosed $Settings
    $set=if($Settings.LauncherServerGroup -or $Settings.LauncherVpnOnly){2}else{1}
    $name="leidians-template-$set.config"
    $template=Read-LauncherLdConfigTemplate $Settings $name
    $directories=@(Get-LauncherManagerDirectories $Settings|Sort-Object -Unique)
    Close-LauncherMultiInstanceManagers $directories
    foreach($folder in $directories){
        $path=Join-Path $folder 'vms\config\leidians.config'
        if(-not [IO.Directory]::Exists([IO.Path]::GetDirectoryName($path))){throw 'The global LDPlayer config directory is missing.'}
        $wasEmpty=[IO.File]::Exists($path) -and (Test-LauncherLdConfigBlank ([IO.File]::ReadAllText($path)))
        $current=if([IO.File]::Exists($path)){Read-LauncherLdConfigObject $path -AllowEmpty}else{[pscustomobject]@{}}
        foreach($property in $template.PSObject.Properties){$current|Add-Member NoteProperty $property.Name $property.Value -Force}
        Assert-AllBackupEmulatorsClosed $Settings
        Close-LauncherMultiInstanceManagers $directories
        Set-LauncherLdConfigFile $path $current
        if($wasEmpty){Write-Host "Empty global LDPlayer settings rebuilt from $name : $path"}
        Write-Host "Global LDPlayer settings: $name applied to $path"
    }
}

function Get-LauncherLdConfigDefaults {
    param([string]$Name)
    switch($Name){
        'leidian0-template-1.config' {return '{
    "propertySettings.phoneIMEI": "010138025159886",
    "propertySettings.phoneIMSI": "460001133111870",
    "propertySettings.phoneSimSerial": "89860031725141778765",
    "propertySettings.phoneAndroidId": "fd7aa82d82a1a123",
    "propertySettings.phoneModel": "SM-S908N",
    "propertySettings.phoneManufacturer": "samsung",
    "propertySettings.macAddress": "00DB0C3543D3",
    "statusSettings.playerName": "",
    "basicSettings.verticalSync": false,
    "basicSettings.fsAutoSize": 1,
    "statusSettings.sharedApplications": "C:/Users/manue/OneDrive/Documents/XuanZhi9/Applications",
    "statusSettings.sharedPictures": "C:/Users/manue/OneDrive/Documents/XuanZhi9/Pictures",
    "statusSettings.sharedMisc": "C:/Users/manue/OneDrive/Documents/XuanZhi9/Misc",
    "basicSettings.left": 1479,
    "basicSettings.top": 568,
    "basicSettings.width": 480,
    "basicSettings.height": 270,
    "basicSettings.realHeigh": 305,
    "basicSettings.realWidth": 520,
    "networkSettings.networkEnable": true,
    "basicSettings.isForstStart": false,
    "basicSettings.mulFsAddSize": 0,
    "basicSettings.mulFsAutoSize": 2,
    "basicSettings.autoRun": false,
    "basicSettings.rootMode": false,
    "statusSettings.closeOption": 0,
    "basicSettings.heightFrameRate": false,
    "basicSettings.adbDebug": 1,
    "advancedSettings.resolution": {
        "width": 480,
        "height": 270
    },
    "advancedSettings.resolutionDpi": 80,
    "advancedSettings.cpuCount": 2,
    "advancedSettings.memorySize": 4096,
    "propertySettings.phoneNumber": "",
    "basicSettings.autoRotate": true,
    "basicSettings.isForceLandscape": true,
    "basicSettings.standaloneSysVmdk": false,
    "basicSettings.lockWindow": false,
    "advancedSettings.micphoneName": "",
    "advancedSettings.speakerName": "",
    "networkSettings.networkSwitching": true,
    "networkSettings.networkStatic": false,
    "networkSettings.networkAddress": "0.0.0.0",
    "networkSettings.networkGateway": "0.0.0.0",
    "networkSettings.networkSubnetMask": "255.255.255.0",
    "networkSettings.networkDNS1": "8.8.8.8",
    "networkSettings.networkDNS2": "8.8.4.4",
    "networkSettings.networkInterface": "",
    "basicSettings.disableMouseFastOpt": true,
    "basicSettings.cjztdisableMouseFastOpt_new": 0,
    "basicSettings.HDRQuality": 0,
    "basicSettings.qjcjdisableMouseFast": 1,
    "basicSettings.fps": 60,
    "basicSettings.astc": true,
    "hotkeySettings.backKey": {
        "modifiers": 0,
        "key": 27
    },
    "hotkeySettings.homeKey": {
        "modifiers": 0,
        "key": 112
    },
    "hotkeySettings.appSwitchKey": {
        "modifiers": 0,
        "key": 113
    },
    "hotkeySettings.menuKey": {
        "modifiers": 0,
        "key": 114
    },
    "hotkeySettings.zoomInKey": {
        "modifiers": 0,
        "key": 115
    },
    "hotkeySettings.zoomOutKey": {
        "modifiers": 0,
        "key": 116
    },
    "hotkeySettings.bossKey": {
        "modifiers": 2,
        "key": 81
    },
    "hotkeySettings.shakeKey": {
        "modifiers": 0,
        "key": 0
    },
    "hotkeySettings.operationRecordKey": {
        "modifiers": 0,
        "key": 121
    },
    "hotkeySettings.operationRecordPauseKey": {
        "modifiers": 0,
        "key": 0
    },
    "hotkeySettings.operationRecordShowFrame": {
        "modifiers": 2,
        "key": 56
    },
    "hotkeySettings.fullScreenKey": {
        "modifiers": 0,
        "key": 122
    },
    "hotkeySettings.showMappingKey": {
        "modifiers": 0,
        "key": 123
    },
    "hotkeySettings.videoRecordKey": {
        "modifiers": 0,
        "key": 119
    },
    "hotkeySettings.mappingRecordKey": {
        "modifiers": 0,
        "key": 117
    },
    "hotkeySettings.keyboardModelKey": {
        "modifiers": 2,
        "key": 70
    },
    "hotkeySettings.soundAddKey": {
        "modifiers": 2,
        "key": 107
    },
    "hotkeySettings.soundSubKey": {
        "modifiers": 2,
        "key": 109
    },
    "hotkeySettings.screenCutKey": {
        "modifiers": 2,
        "key": 48
    },
    "hotkeySettings.miniKey": {
        "modifiers": 2,
        "key": 112
    },
    "hotkeySettings.multiKey": {
        "modifiers": 2,
        "key": 50
    },
    "hotkeySettings.installApkKey": {
        "modifiers": 2,
        "key": 51
    },
    "hotkeySettings.shareFileKey": {
        "modifiers": 2,
        "key": 53
    },
    "hotkeySettings.locationKey": {
        "modifiers": 2,
        "key": 55
    },
    "hotkeySettings.syncKey": {
        "modifiers": 0,
        "key": 120
    }
}'}
        'leidian0-template-2.config' {return '{
    "propertySettings.phoneIMEI": "010138025159886",
    "propertySettings.phoneIMSI": "460001133111870",
    "propertySettings.phoneSimSerial": "89860031725141778765",
    "propertySettings.phoneAndroidId": "fd7aa82d82a1a123",
    "propertySettings.phoneModel": "SM-S908N",
    "propertySettings.phoneManufacturer": "samsung",
    "propertySettings.macAddress": "00DB0C3543D3",
    "statusSettings.playerName": "",
    "basicSettings.verticalSync": false,
    "basicSettings.fsAutoSize": 1,
    "statusSettings.sharedApplications": "C:/Users/manue/OneDrive/Documents/XuanZhi9/Applications",
    "statusSettings.sharedPictures": "C:/Users/manue/OneDrive/Documents/XuanZhi9/Pictures",
    "statusSettings.sharedMisc": "C:/Users/manue/OneDrive/Documents/XuanZhi9/Misc",
    "basicSettings.left": 1479,
    "basicSettings.top": 568,
    "basicSettings.width": 480,
    "basicSettings.height": 270,
    "basicSettings.realHeigh": 305,
    "basicSettings.realWidth": 520,
    "networkSettings.networkEnable": true,
    "basicSettings.isForstStart": false,
    "basicSettings.mulFsAddSize": 0,
    "basicSettings.mulFsAutoSize": 2,
    "basicSettings.autoRun": false,
    "basicSettings.rootMode": false,
    "statusSettings.closeOption": 0,
    "basicSettings.heightFrameRate": false,
    "basicSettings.adbDebug": 1,
    "advancedSettings.resolution": {
        "width": 1920,
        "height": 1080
    },
    "advancedSettings.resolutionDpi": 80,
    "advancedSettings.cpuCount": 4,
    "advancedSettings.memorySize": 8192,
    "propertySettings.phoneNumber": "",
    "basicSettings.autoRotate": true,
    "basicSettings.isForceLandscape": true,
    "basicSettings.standaloneSysVmdk": false,
    "basicSettings.lockWindow": false,
    "advancedSettings.micphoneName": "",
    "advancedSettings.speakerName": "",
    "networkSettings.networkSwitching": true,
    "networkSettings.networkStatic": false,
    "networkSettings.networkAddress": "0.0.0.0",
    "networkSettings.networkGateway": "0.0.0.0",
    "networkSettings.networkSubnetMask": "255.255.255.0",
    "networkSettings.networkDNS1": "8.8.8.8",
    "networkSettings.networkDNS2": "8.8.4.4",
    "networkSettings.networkInterface": "",
    "basicSettings.disableMouseFastOpt": true,
    "basicSettings.cjztdisableMouseFastOpt_new": 0,
    "basicSettings.HDRQuality": 0,
    "basicSettings.qjcjdisableMouseFast": 1,
    "basicSettings.fps": 60,
    "basicSettings.astc": true,
    "hotkeySettings.backKey": {
        "modifiers": 0,
        "key": 27
    },
    "hotkeySettings.homeKey": {
        "modifiers": 0,
        "key": 112
    },
    "hotkeySettings.appSwitchKey": {
        "modifiers": 0,
        "key": 113
    },
    "hotkeySettings.menuKey": {
        "modifiers": 0,
        "key": 114
    },
    "hotkeySettings.zoomInKey": {
        "modifiers": 0,
        "key": 115
    },
    "hotkeySettings.zoomOutKey": {
        "modifiers": 0,
        "key": 116
    },
    "hotkeySettings.bossKey": {
        "modifiers": 2,
        "key": 81
    },
    "hotkeySettings.shakeKey": {
        "modifiers": 0,
        "key": 0
    },
    "hotkeySettings.operationRecordKey": {
        "modifiers": 0,
        "key": 121
    },
    "hotkeySettings.operationRecordPauseKey": {
        "modifiers": 0,
        "key": 0
    },
    "hotkeySettings.operationRecordShowFrame": {
        "modifiers": 2,
        "key": 56
    },
    "hotkeySettings.fullScreenKey": {
        "modifiers": 0,
        "key": 122
    },
    "hotkeySettings.showMappingKey": {
        "modifiers": 0,
        "key": 123
    },
    "hotkeySettings.videoRecordKey": {
        "modifiers": 0,
        "key": 119
    },
    "hotkeySettings.mappingRecordKey": {
        "modifiers": 0,
        "key": 117
    },
    "hotkeySettings.keyboardModelKey": {
        "modifiers": 2,
        "key": 70
    },
    "hotkeySettings.soundAddKey": {
        "modifiers": 2,
        "key": 107
    },
    "hotkeySettings.soundSubKey": {
        "modifiers": 2,
        "key": 109
    },
    "hotkeySettings.screenCutKey": {
        "modifiers": 2,
        "key": 48
    },
    "hotkeySettings.miniKey": {
        "modifiers": 2,
        "key": 112
    },
    "hotkeySettings.multiKey": {
        "modifiers": 2,
        "key": 50
    },
    "hotkeySettings.installApkKey": {
        "modifiers": 2,
        "key": 51
    },
    "hotkeySettings.shareFileKey": {
        "modifiers": 2,
        "key": 53
    },
    "hotkeySettings.locationKey": {
        "modifiers": 2,
        "key": 55
    },
    "hotkeySettings.syncKey": {
        "modifiers": 0,
        "key": 120
    }
}'}
        'leidians-template-1.config' {return '{
    "languageId": "en_US",
    "productLanguageId": "en_US",
    "channelOpenId": "0",
    "channelLastOpenId": "0",
    "reduceAudio": true,
    "isSSD": true,
    "fromInstall": false,
    "strp": "apien",
    "reportPCInfoTime": "20261202",
    "lastZoneArea": "Asia/Singapore",
    "lastZoneName": "Malay Peninsula Standard Time",
    "vipMode": false,
    "isBaseboard": true,
    "hyperOptime": "20261201",
    "nextCheckupdateTime": 1796151195,
    "noiceUserRed": true,
    "hasPluginLast": false,
    "framesPerSecond": 3,
    "displayMode": false,
    "vmdkFastMode": false,
    "cloneFromSmallDisk": false,
    "windowsAlignType": 0,
    "windowsRowCount": 5,
    "windowsAutoSize": true,
    "sortwndnotoutscreen": true,
    "moreScreenSortInSame": true,
    "windowsOrigin": {
        "x": 0,
        "y": 0
    },
    "windowsOffset": {
        "x": 40,
        "y": 40
    },
    "batchStartInterval": 5,
    "batchNewCount": 5,
    "batchCloneCount": 5,
    "windowsRecordPos": true
}'}
        'leidians-template-2.config' {return '{
    "languageId": "en_US",
    "productLanguageId": "en_US",
    "channelOpenId": "0",
    "channelLastOpenId": "0",
    "reduceAudio": true,
    "isSSD": true,
    "fromInstall": false,
    "strp": "apien",
    "reportPCInfoTime": "20261202",
    "lastZoneArea": "Asia/Singapore",
    "lastZoneName": "Malay Peninsula Standard Time",
    "vipMode": false,
    "isBaseboard": true,
    "hyperOptime": "20261201",
    "nextCheckupdateTime": 1796151195,
    "noiceUserRed": true,
    "hasPluginLast": false,
    "framesPerSecond": 30,
    "displayMode": false,
    "vmdkFastMode": false,
    "cloneFromSmallDisk": false,
    "windowsAlignType": 0,
    "windowsRowCount": 5,
    "windowsAutoSize": true,
    "sortwndnotoutscreen": true,
    "moreScreenSortInSame": true,
    "windowsOrigin": {
        "x": 0,
        "y": 0
    },
    "windowsOffset": {
        "x": 40,
        "y": 40
    },
    "batchStartInterval": 5,
    "batchNewCount": 5,
    "batchCloneCount": 5,
    "windowsRecordPos": true
}'}
        default{throw 'Unknown LDPlayer settings template.'}
    }
}

function Get-LauncherDefaultConfigValues {
    return @{
        'RestoreBackupFile'=''
        'GamePackages'='local.deltalite.a,local.deltalite.b'
        'EmulatorsPerServerLink'='5'
        'MaxLoadingInstances'='6'
        'LoadingInstanceThreshold'='10'
        'MaxLoadingInstancesAboveThreshold'='4'
        'AutoRestartHours'='3'
        'InstanceLaunchDelay'='5'
        'InstanceRelaunchDelay'='5'
        'ExcludedLdPlayerIds'='0'
        'LogSnapshotLdPlayerId'=''
        'LdPlayerInstallPath'='C:\LDPlayer\LDPlayer9'
        'LdPlayerOpenTimeout'='60'
        'LauncherOpenTimeout'='60'
        'GameJoinTimeout'='300'
        'GameHomeTimeout'='60'
        'GameReadyLogMarker'='HandoffComplete'
        'CommandTimeout'='30'
        'UniversalAdbInterval'='2'
        'PollInterval'='2'
        'RetryDelay'='3'
        'LauncherRelaunchDelay'='3'
        'MaxServerLinkAttempts'='0'
        'MinCheckDelay'='2'
        'MonitorGame'='1'
        'GameCheckInterval'='20'
        'AllEmulatorsUsePlaceId'='0'
        'AllEmulatorsPlaceId'=''
        'RobloxEndpointInterval'='10'
        'RobloxEndpointProxy'=''
        'InstanceOpenTimeoutLimit'='2'
        'AppCrashLimit'='2'
        'PackageCheckFailuresBeforeRestart'='1'
        'PackageCheckRecoveryCyclesBeforeRestore'='2'
        'RecoveryMode'='Template'
        'RecoveryTemplateId'='0'
        'PackageCheckRetryDelay'='10'
        'MaxRestoringInstances'='1'
        'AppStateRecoveryTimeout'='30'
        'AppAttemptFailureLimit'='3'
        'EarlyDisconnectWindowSeconds'='300'
        'EarlyDisconnectFailureLimit'='1'
        'InstancesPerRow'='10'
        'ResetInstanceCount'='15'
        'SkipRepairNextStart'='1'
        'GroupServerLink'=''
        'VpnPollInterval'='2'
        'VpnFailuresBeforeInstanceRestoration'='2'
        'PiaProtectedTimeout'='30'
        'PiaServerGroup'='ALL'
        'SelectedEmulatorGroup'='0'
        'LaunchMode'='GamesAndVpn'
    }
}

function Enter-LauncherAdbInterval {
    param([string[]]$Arguments,[switch]$IgnoreStop)
    if(-not $Arguments.Count -or $Arguments[0] -notin @('adb','runapp','killapp','installapp','uninstallapp','push','pull','action','scan','backupapp','restoreapp')){return $null}
    $id=[int]$InstanceIndex;$position=[array]::IndexOf($Arguments,'--index')
    if($position -ge 0 -and $position+1 -lt $Arguments.Count){$id=[int]$Arguments[$position+1]}
    if($id -lt 0){throw 'ADB command has no valid emulator ID.'}
    $installation=[string]$Config.LdPlayerInstallPath
    if(-not $installation -and $Config.LdConsolePath){$installation=[IO.Path]::GetDirectoryName($Config.LdConsolePath)}
    if(-not $installation){$installation=$PSScriptRoot}
    Initialize-LauncherAdbInterval
    $stop=if($IgnoreStop){''}else{[string]$Config.StopFilePath}
    if(-not $IgnoreStop -and (Test-FlowStopRequested)){throw [OperationCanceledException]::new('Stopped before the next ADB command.')}
    try{return [LauncherAdbInterval]::Enter($installation,$id,(Get-UniversalAdbInterval),$stop)}
    catch{if($_.Exception.InnerException -is [OperationCanceledException]){throw [OperationCanceledException]::new($_.Exception.InnerException.Message)};throw}
}
function Initialize-LauncherAdbInterval {
    if('LauncherAdbInterval' -as [type]){return}
    $gate=[string]::Intern('Launcher.UniversalAdbInterval');[Threading.Monitor]::Enter($gate)
    try{if(-not ('LauncherAdbInterval' -as [type])){Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Diagnostics;
using System.Threading;
using System.Collections.Generic;

public static class LauncherAdbInterval {
    sealed class Gate {
        internal readonly SemaphoreSlim Semaphore=new SemaphoreSlim(1,1);
        internal long Finished;
    }
    sealed class Lease : IDisposable {
        Gate gate;
        internal Lease(Gate value){gate=value;}
        public void Dispose(){
            Gate value=Interlocked.Exchange(ref gate,null);
            if(value==null)return;
            value.Finished=Stopwatch.GetTimestamp();
            value.Semaphore.Release();
        }
    }
    static readonly object sync=new object();
    static readonly Dictionary<string,Gate> gates=new Dictionary<string,Gate>(StringComparer.OrdinalIgnoreCase);
    static void CheckStop(string path){if(!String.IsNullOrEmpty(path)&&File.Exists(path))throw new OperationCanceledException("Stopped while waiting for the universal ADB interval.");}
    public static IDisposable Enter(string installation,int id,double seconds,string stop){
        if(id<0||seconds<=0||Double.IsNaN(seconds)||Double.IsInfinity(seconds))throw new ArgumentOutOfRangeException();
        string key=Path.GetFullPath(installation).TrimEnd('\\','/')+"|"+id;
        Gate gate;lock(sync){if(!gates.TryGetValue(key,out gate)){gate=new Gate();gates.Add(key,gate);}}
        while(true){CheckStop(stop);if(gate.Semaphore.Wait(50))break;}
        try{
            while(true){
                CheckStop(stop);
                double remaining=gate.Finished==0?0:seconds-(Stopwatch.GetTimestamp()-gate.Finished)/(double)Stopwatch.Frequency;
                if(remaining<=0)return new Lease(gate);
                Thread.Sleep((int)Math.Max(1,Math.Min(50,Math.Ceiling(remaining*1000))));
            }
        }catch{gate.Semaphore.Release();throw;}
    }
}

'@}}
    finally{[Threading.Monitor]::Exit($gate)}
}
function Get-UniversalAdbInterval {
    param($Settings=$Config)
    if(-not $Settings -or -not $Settings.Contains('UniversalAdbInterval')){return 2}
    $seconds=0
    if(-not [int]::TryParse([string]$Settings.UniversalAdbInterval,[ref]$seconds) -or $seconds -lt 1 -or $seconds -gt 86400){throw 'UniversalAdbInterval must be a whole number from 1 to 86400.'}
    return $seconds
}
function Start-LauncherUiAppDataExport {
    if($Ui.RenewTask){throw 'Wait for emulator renewal to finish or cancel it first.'}

    if($Ui.AccountFormTask){throw 'Wait for account form filling to finish or cancel it first.'}

    if($Ui.ImportTask){throw 'Wait for app-data import to finish or cancel it first.'}
    if($Ui.ExportTask){[IO.File]::WriteAllText($Ui.ExportTask.StopPath,'stop');Set-LauncherUiProperty $Ui.ExportData Text 'Cancelling export...';Set-LauncherUiProperty $Ui.ExportData Enabled $false;return}
    if(($Ui.Process -and -not $Ui.Process.HasExited) -or (Test-LauncherRunning $Ui.Directory) -or $Ui.ForceClosePending -or $Ui.ForceCloseTask -or $Ui.ArrangeTask){throw 'Stop the tool and wait for other operations before exporting app data.'}
    $settings=Read-FlowConfig $Ui.ConfigPath
    Assert-LauncherRenewalFinished $settings
    Assert-LauncherAppDataInstancesClosed $settings 'exporting app data'
    $text=[IO.File]::ReadAllText($Ui.LauncherPath);$marker=':LAUNCHER_'+'POWERSHELL';$tokens=$null;$errors=$null
    $ast=[Management.Automation.Language.Parser]::ParseInput($text.Substring($text.LastIndexOf($marker)+$marker.Length),[ref]$tokens,[ref]$errors)
    if($errors.Count){throw 'The launcher could not prepare the export worker.'}
    $definitions=$ast.FindAll({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst]},$true).Extent.Text -join "`n"
    $worker=[Management.Automation.PowerShell]::Create();$stop=Join-Path ([IO.Path]::GetTempPath()) ('launcher-export-'+[guid]::NewGuid().ToString('N')+'.stop')
    try{
        $code='param($Definitions,$Settings,$StopPath) $ErrorActionPreference="Stop"; . ([scriptblock]::Create($Definitions)); $Config=$Settings; Initialize-OfflineDiskNative; Invoke-LauncherAppDataExport $Settings $StopPath'
        $null=$worker.AddScript($code).AddArgument($definitions).AddArgument($settings).AddArgument($stop)
        $handle=$worker.BeginInvoke();$Ui.ExportTask=@{Worker=$worker;Handle=$handle;StopPath=$stop}
        Set-LauncherUiProperty $Ui.ExportData Text 'Cancel export'
        if($Ui.Tabs){$Ui.Tabs.SelectedTab=$Ui.LogTab}
        Add-LauncherUiLog "Exporting saved app data; only confirmed model/image assets are excluded.`r`n"
        Update-LauncherUi
    }catch{$worker.Dispose();throw}
}
function Receive-LauncherOfflineToolFile {
    param([string]$Uri,[string]$Destination,[string]$StopPath,[string]$Hash='',[ValidateSet('SHA256','SHA512')][string]$Algorithm='SHA512')
    $name=[IO.Path]::GetFileName(([uri]$Uri).LocalPath)
    $sources=@(Get-LauncherOfflineDownloadUris $Uri)
    for($attempt=1;$attempt -le 3;$attempt++){
        if([IO.File]::Exists($StopPath)){throw [OperationCanceledException]::new('Portable tool download cancelled.')}
        $client=[Net.WebClient]::new();$part=$Destination+'.download-'+[guid]::NewGuid().ToString('N');$job=$null;$failure=$null
        try{
            $source=$sources[($attempt-1)%$sources.Count]
            $job=$client.DownloadFileTaskAsync($source,$part);$watch=[Diagnostics.Stopwatch]::StartNew();$nextProgress=60
            while(-not $job.IsCompleted){
                if([IO.File]::Exists($StopPath)){$client.CancelAsync();throw [OperationCanceledException]::new('Portable tool download cancelled.')}
                if($watch.Elapsed.TotalSeconds -gt (Get-LauncherOfflineDownloadTimeout)){$client.CancelAsync();throw [TimeoutException]::new('Portable tool download exceeded its time limit.')}
                if($watch.Elapsed.TotalSeconds -ge $nextProgress){Write-Host ("Downloading $name (attempt $attempt/3): $nextProgress seconds elapsed...");$nextProgress+=60}
                Start-Sleep -Milliseconds 100
            }
            $null=$job.GetAwaiter().GetResult()
            if($Hash -and (Get-FileHash -LiteralPath $part -Algorithm $Algorithm).Hash -ine $Hash){throw 'Portable tool package checksum did not match. The downloaded file was not used.'}
            if([IO.File]::Exists($Destination)){[IO.File]::Replace($part,$Destination,[NullString]::Value)}else{[IO.File]::Move($part,$Destination)}
            return
        }catch [OperationCanceledException]{throw}
        catch{$failure=$_}
        finally{
            if($job -and -not $job.IsCompleted){$client.CancelAsync();try{$null=([IAsyncResult]$job).AsyncWaitHandle.WaitOne(2000)}catch{}}
            $client.Dispose();if([IO.File]::Exists($part)){try{[IO.File]::Delete($part)}catch{}}
        }
        if($attempt -lt 3){$nextSource=[uri]$sources[$attempt%$sources.Count];Write-Host ("Portable tool download interrupted: $name. Trying $($nextSource.Host) ($($attempt+1)/3)...")}
        else{throw ("Portable tool download failed after 3 attempts: $name. "+$failure.Exception.GetBaseException().Message+' Check Internet access or copy offline-tools from the launcher package beside the launcher, then Start again.')}
    }
}
function Initialize-LauncherOfflineImportTools {
    param($Settings,[string]$StopPath)
    $directory=(Get-LauncherConfigRoot $Settings.ConfigFilePath);$tools=Join-Path $directory 'offline-tools'
    $expected=ConvertFrom-Json @'
{
  "Files": {
    "cygblkid-1.dll": "876BFF927AC5F50BE592153599F2A24B3EAC7D857AE208294580325AADCDF6A1",
    "cygz.dll": "1307A368724FA505FAC71AB0551B969F2E0AB38ECED3CEB962D3F88835E57A05",
    "cygwin1.dll": "ED9D5379061E5DE79C3375CC62246C2142EA1C97D94F4D16BFBEA6FB1B7FC889",
    "cyge2p-2.dll": "78AC95572CFC877698BB0B5387B01923BF6E5681B3C6BD8335BEC1E54A595389",
    "cygss-2.dll": "EBFFB56BEB6059CB3970C288E157ADA1168079E6825BF438C16A451F67051720",
    "cygzstd-1.dll": "7A77D0ACB90FB238515E570C4A8D9C16D190FB75CC334478BE0D589C1FB1E8AC",
    "cygintl-8.dll": "898D8279DA22F88FAD04EE2ED9A82572A6BC6B425893849BCB8ECAC76148FE48",
    "e2fsprogs-NOTICE.txt": "5DA5EF153E559C1D990D4C3EEDBEDD4442DB892D37EAE1F35FFF069DE8EC9020",
    "cyguuid-1.dll": "9ABD4A72F3144C9AA9D7B61BF4D57794859434067D93AC998EECF911BCFE6B47",
    "e2fsck.exe": "AADFCFBB1F69E2E4AF9980C566F718D34177ACB4529A6AE29AF4F2F01984F378",
    "cyggcc_s-seh-1.dll": "2AA1CB02F63B828C7FDBF0C23E7CC7832047184913C7D81DB5D5102CAEF0A4EB",
    "cygext2fs-2.dll": "B958E08A0C03BB5C48905F2360E97BAC82379EA038EFC946490BC9D91BB34778",
    "debugfs.exe": "CB2228400B88B60E685D7CA8815B7F3D7773AEB53F2943586545B66568DD745A",
    "cygiconv-2.dll": "EF60AC449EC718C1724BAD21C9E0C9904659ADA9644F3AC7EA8AD5D5B8D8140E",
    "cygcom_err-2.dll": "00AE02A58608150CD8769E63516107E48536405B39034C906740BDC2594FCED5",
    "zstd.exe": "8076AAE03FEAC7C66B319579E82172EED168DEED2A3F25E5E2D3C60F55E84111"
  }
}
'@
    $valid=$true
    foreach($property in $expected.Files.PSObject.Properties){$path=Join-Path $tools $property.Name;Assert-LauncherManagedPath $path $directory;if(-not [IO.File]::Exists($path) -or (Get-FileHash -LiteralPath $path).Hash -ine $property.Value){$valid=$false;break}}
    if(-not $valid){
        $packages=ConvertFrom-Json @'
[
  {
    "name": "e2fsprogs",
    "path": "x86_64/release/e2fsprogs/e2fsprogs-1.44.5-1.tar.xz",
    "size": 783804,
    "sha512": "32730dee0384e1dd8557982133c98e896ceda8e445e0a794413cda32349ac429997dbc7a338d34480b22bafe624a83454fb8d22fbb3b90c771eb95ed345814e1"
  },
  {
    "name": "cygwin",
    "path": "x86_64/release/cygwin/cygwin-3.6.12-1-x86_64.tar.xz",
    "size": 1621132,
    "sha512": "c2ceaed3f6fb6c52c30c3fc06fe0ace4b5d9c452dc0a20fd31ffbeb46fd3f98cdea82136ff2feb6d889cb56731336808925f93b85bd9315f5fd544848a2bc582"
  },
  {
    "name": "libext2fs2",
    "path": "x86_64/release/e2fsprogs/libext2fs2/libext2fs2-1.44.5-1.tar.xz",
    "size": 126164,
    "sha512": "55e1ccb30354f84ac88762db54efc4d4d8d7475062935214795a26a48b7a72e897d4a870ff72c82ae3a7cd6924ff903ec52773f0b004d490a759b2cb2d7907ce"
  },
  {
    "name": "libcom_err2",
    "path": "x86_64/release/e2fsprogs/libcom_err2/libcom_err2-1.44.5-1.tar.xz",
    "size": 4132,
    "sha512": "3344fbc09364d789e92a81af5ba1e830dd47cef3392a1ee389a2fd49a9cc56a63afc78bebefb92c025d8222e6e454c114d572f0f395e5e20ede2b2266b0fe709"
  },
  {
    "name": "libe2p2",
    "path": "x86_64/release/e2fsprogs/libe2p2/libe2p2-1.44.5-1.tar.xz",
    "size": 10024,
    "sha512": "9d56cd56ffc2488806588bce243761ce5a8719492ee974b6140a09253024a3e35242b398b92c80e873799ed7b909a14bb8d0f410879d83ab457d6db5dbb14430"
  },
  {
    "name": "libss2",
    "path": "x86_64/release/e2fsprogs/libss2/libss2-1.44.5-1.tar.xz",
    "size": 8132,
    "sha512": "a434560c0b52e5a13ee035346a6d3217d8d39026abe9f4f3cfafed7a16daef33c1322a18bbd99fcfd89fd702812e3463fafa521e78617f478600846a46c5ca9e"
  },
  {
    "name": "libintl8",
    "path": "x86_64/release/gettext/libintl8/libintl8-0.26-1-x86_64.tar.xz",
    "size": 60324,
    "sha512": "7366bfe8a92c8992bc8d428143b3664d8b87f566060910efb4c4d37bba65026faeac4bcd93d67b6e0390b8d82bf787d9fec4bbbea488d10fd349f238e54ff9e2"
  },
  {
    "name": "libiconv2",
    "path": "x86_64/release/libiconv/libiconv2/libiconv2-1.19-2-x86_64.tar.xz",
    "size": 555664,
    "sha512": "a1b23e24e0a495e7163923bcf40a4b933403e0826cfc0d9bde785bc92c909b8c4fb94b1e6b2c0242f4328a723855e72ff3baab9f557ef855b7fe7a7d901b0943"
  },
  {
    "name": "libblkid1",
    "path": "x86_64/release/util-linux/libblkid1/libblkid1-2.40.2-2.tar.xz",
    "size": 120936,
    "sha512": "d931c47cce5a7caf18799a16ed526e0f0d0f82c0f6d0af952420d50d88f1e0f0ea9d6c07be72f9d0baa06a3299b2db8c3bd3c43d13d94400edc816e7c00da148"
  },
  {
    "name": "libuuid1",
    "path": "x86_64/release/util-linux/libuuid1/libuuid1-2.40.2-2.tar.xz",
    "size": 12532,
    "sha512": "3ba0c5d5a401c88796077e9f45164532408882f2f5d9f0ab99b2fdf6eb915917250124cde3653a7c53b648866e091aa3baf3304d0b243337f0d4e254a7631f55"
  },
  {
    "name": "libgcc1",
    "path": "x86_64/release/gcc/libgcc1/libgcc1-14.4.0-1-x86_64.tar.zst",
    "size": 59166,
    "sha512": "5ac8a56e5eee285efcd6dbd05a473e795e181021d7194b8a98dfe2fa201a71f0abe2908e0b4c81490eb5ef472efaeac8e56a61a5f289eee4ad6e90e52a844ff8"
  },
  {
    "name": "libzstd1",
    "path": "x86_64/release/zstd/libzstd1/libzstd1-1.6.0-1-x86_64.tar.zst",
    "size": 258475,
    "sha512": "3a29498017396777ca93f0f595cf44f912bbd6f4bba733e4f78870fae0893cdc2d22fa5b97ab980182010781499e20a6d19fa2bb8e647ff91f7e182f4fb6e844"
  },
  {
    "name": "zlib0",
    "path": "x86_64/release/zlib/zlib0/zlib0-1.4-1-x86_64.tar.zst",
    "size": 46925,
    "sha512": "2aa35b5560283f6ace3f53af7df5feab55de5f3bed4edbb4ee8da9d2a498ff9c031b3276a8267cc963fe717f5ee25c6440ec42103b6cc92f7ecc387f9f0bb63c"
  }
]
'@
        $seven=Join-Path $Settings.LdPlayerInstallPath '7za.exe';if(-not [IO.File]::Exists($seven)){throw 'LDPlayer 7za.exe is missing; portable import tools could not be prepared.'}
        $stage=Join-Path $directory ('offline-tools-download-'+[guid]::NewGuid().ToString('N'));$null=[IO.Directory]::CreateDirectory($stage)
        $null=[IO.Directory]::CreateDirectory($tools)
        [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        try{
            foreach($package in $packages){
                if([IO.File]::Exists($StopPath)){throw [OperationCanceledException]::new('Import preparation cancelled.')}
                Write-Host ('Preparing offline tool: '+$package.name)
                $layer=Join-Path $stage $package.name;$null=[IO.Directory]::CreateDirectory($layer);$archive=Join-Path $layer ('package.tar'+[IO.Path]::GetExtension([string]$package.path))
                Receive-LauncherVerifiedToolPackage ('https://mirrors.sonic.net/cygwin/'+$package.path) $archive $tools ([string]$package.sha512) 'SHA512' $StopPath
                if((Get-FileHash -LiteralPath $archive -Algorithm SHA512).Hash -ine $package.sha512){throw ('Portable tool package verification failed: '+$package.name)}
                Expand-LauncherOfflineToolPackage $seven $archive $layer $tools $stage $expected $package.path $package.name $StopPath
            }
            $notice=Join-Path $tools 'NOTICE';if([IO.File]::Exists($notice)){[IO.File]::Copy($notice,(Join-Path $tools 'e2fsprogs-NOTICE.txt'),$true);[IO.File]::Delete($notice)}
        }finally{Assert-LauncherManagedPath $stage $directory;if([IO.Directory]::Exists($stage)){foreach($item in @(Get-ChildItem -LiteralPath $stage -Recurse -Force)){Assert-LauncherManagedPath $item.FullName $directory};[IO.Directory]::Delete($stage,$true)}}
    }
    foreach($property in $expected.Files.PSObject.Properties){$path=Join-Path $tools $property.Name;if(-not [IO.File]::Exists($path) -or (Get-FileHash -LiteralPath $path).Hash -ine $property.Value){throw 'Portable offline tool files did not verify.'}}
    $version=Invoke-LauncherOfflineTool (Join-Path $tools 'debugfs.exe') @('-V') $tools $StopPath
    if($version.ExitCode -or ($version.Output+$version.Error) -notmatch 'debugfs 1[.]44[.]5'){throw 'The portable filesystem tool is incompatible with this PC.'}
    return $tools
}
function Write-LauncherImportPhase {
    param([string]$Message)
    Write-Host ('APP_IMPORT_PROGRESS|'+$Message)
}
function Get-LauncherAppImportPlan {
    param($Settings,[string]$ExportDirectory)
    $root=[IO.Path]::GetFullPath($ExportDirectory).TrimEnd('\');Assert-LauncherManagedPath $root ([IO.Path]::GetPathRoot($root))
    $launcher=(Get-LauncherConfigRoot $Settings.ConfigFilePath)
    foreach($folder in @('backup','restore','app-data')){$cleared=[IO.Path]::GetFullPath((Join-Path $launcher $folder));if($root -ieq $cleared -or $root.StartsWith($cleared+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Keep the selected export outside backup, restore and app-data because import resets those folders.'}}
    $path=Join-Path $root 'export.json';Assert-LauncherManagedPath $path $root
    if(-not [IO.File]::Exists($path)){throw 'Select a completed app-data-export folder containing export.json.'}
    $manifest=ConvertFrom-Json ([IO.File]::ReadAllText($path))
    $recover=$manifest.State -ceq 'Incomplete' -and [bool]$manifest.CompletedUtc -and [IO.Path]::GetFileName($root).EndsWith('.incomplete',[StringComparison]::OrdinalIgnoreCase)
    if(($manifest.State -cne 'Complete' -and -not $recover) -or $manifest.Kind -notin @('EmulatorAppDataExport','CurrentEmulatorAppDataExport') -or $manifest.Version -notin @(1,2,3)){throw 'This export is incomplete or unsupported.'}
    $groups=@{};$seen=@{}
    foreach($app in $manifest.Apps){
        if([string]$app.EmulatorId -notmatch '^(0|[1-9][0-9]{0,8})$' -or $Settings.GamePackages -notcontains [string]$app.Package){throw 'Exported IDs/packages do not match this launcher configuration.'}
        $id=[int]$app.EmulatorId;$package=[string]$app.Package;$key="$id/$package";$relative="$key/app-data.tar"
        if($seen.ContainsKey($key) -or [string]$app.Archive -cne $relative -or [string]$app.Sha256 -notmatch '^[A-Fa-f0-9]{64}$'){throw 'Export contains duplicate or invalid archive records.'}
        $seen[$key]=$true;$archive=Join-Path $root $relative;Assert-LauncherManagedPath $archive $root
        if(-not [IO.File]::Exists($archive)){throw "Exported archive is missing: $relative"}
        if(-not $groups.ContainsKey($id)){$groups[$id]=@()}
        $groups[$id]+=@{Package=$package;Archive=$archive;Hash=[string]$app.Sha256}
    }
    if(-not $groups.Count -or $groups.Count -gt 1000){throw 'The export must contain between 1 and 1000 emulators.'}
    $plans=@();$target=0
    foreach($id in @($groups.Keys|Sort-Object)){if($groups[$id].Count -ne $Settings.GamePackages.Count){throw "Export $id does not contain both configured apps."};$target++;$plans+=@{SourceId=$id;TargetId=$target;Apps=$groups[$id];Done=$false;Phase='Pending';Hashes=@{}}}
    if($recover){
        if(((@($manifest.EmulatorIds|ForEach-Object{[int]$_}|Sort-Object) -join ',') -cne (@($groups.Keys|Sort-Object) -join ',')) -or ((@($manifest.Packages|Sort-Object) -join ',') -cne (@($Settings.GamePackages|Sort-Object) -join ','))){throw 'The old export has missing or inconsistent app records. It cannot be recovered.'}
        foreach($row in $plans){foreach($app in $row.Apps){if((Get-FileHash -LiteralPath $app.Archive).Hash -ine $app.Hash){throw 'An archive in the old export failed verification. It was left incomplete.'}}}
        $manifest.State='Complete';$manifest|Add-Member NoteProperty RecoveredUtc ([datetime]::UtcNow.ToString('o')) -Force;$manifest|Add-Member NoteProperty Error '' -Force
        Write-TemplateStageManifest $path $manifest
    }
    return @{Directory=$root;ManifestHash=(Get-FileHash -LiteralPath $path).Hash;Plans=$plans;Recovered=$recover}
}
function Get-LauncherOfflineToolError {
    param($Result,[string]$Step)
    $detail=([string]$Result.Error+"`n"+[string]$Result.Output).Trim()
    Write-Host ("$Step (exit $($Result.ExitCode)).`r`n$detail")
    if($detail.Length -gt 800){$detail=$detail.Substring($detail.Length-800)+"`r`nFull details are in the live log."}
    return "$Step (exit $($Result.ExitCode)).`r`n$detail"
}
function Complete-LauncherUiAppDataImport {
    $task=$Ui.ImportTask;if(-not $task -or $task.Completing){return}
    foreach($entry in @($task.Worker.Streams.Information.ReadAll())){if($entry.MessageData){$message=[string]$entry.MessageData;if($message.StartsWith('APP_IMPORT_PROGRESS|',[StringComparison]::Ordinal)){$task.Phase=$message.Substring(20)}else{Add-LauncherUiLog ($message+"`r`n")}}}
    if(-not $task.Handle.IsCompleted){return};$task.Completing=$true
    try{$result=@($task.Worker.EndInvoke($task.Handle));if($task.Worker.Streams.Error.Count){throw $task.Worker.Streams.Error[0].Exception};if(-not $result.Count -or -not $result[-1].Emulators){throw 'Import returned no completed result.'};$message="Imported $($result[-1].Apps) apps into $($result[-1].Emulators) new emulators. Root is OFF; all instances remain closed.";Add-LauncherUiLog ($message+"`r`n");Read-LauncherUiSettings;Read-LauncherUiAccounts;Show-LauncherAppDataNotice $message 'App-data import complete'}
    catch{$message='Import did not finish: '+(Get-LauncherImportFailureMessage $_)+'. Select the same export to resume.';Add-LauncherUiLog ($message+"`r`n");Show-LauncherAppDataNotice $message 'App-data import' -Failure}
    finally{$task.Worker.Dispose();if([IO.File]::Exists($task.StopPath)){[IO.File]::Delete($task.StopPath)};$Ui.ImportTask=$null;Set-LauncherUiProperty $Ui.ImportData Text 'Import app data'}
}
function Set-LauncherImportTargetIds {
    param($Settings,$Plan,$Inventory)
    $highest=0;$vms=Join-Path $Settings.LdPlayerInstallPath 'vms'
    foreach($id in $Inventory.Keys){$highest=[math]::Max($highest,[int]$id)}
    foreach($item in @(Get-ChildItem -LiteralPath $vms -Directory)){
        if($item.Name -match '^leidian(\d+)$'){$value=0;if(-not [int]::TryParse($Matches[1],[ref]$value)){throw 'An existing emulator ID is too large.'};$highest=[math]::Max($highest,$value)}
    }
    foreach($item in @(Get-ChildItem -LiteralPath (Join-Path $vms 'config') -File -Filter 'leidian*.config')){
        if($item.Name -match '^leidian(\d+)[.]config$'){$value=0;if(-not [int]::TryParse($Matches[1],[ref]$value)){throw 'An existing emulator config ID is too large.'};$highest=[math]::Max($highest,$value)}
    }
    if([long]$highest+$Plan.Plans.Count -gt [int]::MaxValue){throw 'There are not enough emulator IDs above the current highest ID.'}
    foreach($row in $Plan.Plans){$highest++;$row.TargetId=$highest}
}
function Initialize-LauncherZstandardDecoder {
    param([string]$Tools,[string]$Stage,$Expected,[string]$StopPath)
    $decoder=Join-Path $Tools 'zstd.exe';$hash=[string]$Expected.Files.'zstd.exe'
    if($hash -notmatch '^[A-Fa-f0-9]{64}$'){throw 'The Zstandard decoder hash is missing from this launcher.'}
    if([IO.File]::Exists($decoder) -and (Get-FileHash -LiteralPath $decoder).Hash -ieq $hash){return $decoder}
    Write-Host 'Preparing Zstandard decompressor...'
    $zipPath=Join-Path $Stage 'zstd-v1.5.7-win64.zip'
    Receive-LauncherVerifiedToolPackage 'https://github.com/facebook/zstd/releases/download/v1.5.7/zstd-v1.5.7-win64.zip' $zipPath $Tools 'ACB4E8111511749DC7A3EBEDCA9B04190E37A17AFEB73F55D4425DBF0B90FAD9' 'SHA256' $StopPath
    if((Get-FileHash -LiteralPath $zipPath).Hash -ine 'ACB4E8111511749DC7A3EBEDCA9B04190E37A17AFEB73F55D4425DBF0B90FAD9'){throw 'The standalone Zstandard package failed verification.'}
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip=[IO.Compression.ZipFile]::OpenRead($zipPath)
    try{
        $entry=$zip.GetEntry('zstd-v1.5.7-win64/zstd.exe')
        if(-not $entry){throw 'The standalone Zstandard package has no supported decoder.'}
        $temporary=Join-Path $Stage 'zstd.exe';[IO.Compression.ZipFileExtensions]::ExtractToFile($entry,$temporary,$true)
        if((Get-FileHash -LiteralPath $temporary).Hash -ine $hash){throw 'The Zstandard decoder failed verification.'}
        [IO.File]::Copy($temporary,$decoder,$true)
    }finally{$zip.Dispose()}
    return $decoder
}
function Show-LauncherAppDataNotice {
    param([string]$Message,[string]$Title,[switch]$Failure)
    $icon=if($Failure){[Windows.Forms.MessageBoxIcon]::Warning}else{[Windows.Forms.MessageBoxIcon]::Information}
    [Windows.Forms.MessageBox]::Show($Ui.Form,$Message,$Title,[Windows.Forms.MessageBoxButtons]::OK,$icon)|Out-Null
}
function Expand-LauncherOfflineToolPackage {
    param([string]$Seven,[string]$Archive,[string]$Layer,[string]$Tools,[string]$Stage,$Expected,[string]$PackagePath,[string]$PackageName,[string]$StopPath)
    $tar=Join-Path $Layer 'package.tar';$format=[IO.Path]::GetExtension($PackagePath).ToLowerInvariant()
    if($format -eq '.xz'){$result=Invoke-LauncherOfflineTool $Seven @('x','-y','-txz',('-o'+$Layer),$Archive) $Stage $StopPath}
    elseif($format -eq '.zst'){$decoder=Initialize-LauncherZstandardDecoder $Tools $Stage $Expected $StopPath;$result=Invoke-LauncherOfflineTool $decoder @('-d','-f','--no-progress','-o',$tar,$Archive) $Stage $StopPath}
    else{throw "Unsupported portable package format for $PackageName : $format"}
    if($result.ExitCode){throw (Get-LauncherOfflineToolError $result "Could not decompress $PackageName [$format]")}
    if(-not [IO.File]::Exists($tar)){throw "Decompression returned no TAR file for $PackageName [$format]."}
    $result=Invoke-LauncherOfflineTool $Seven @('e','-y',('-o'+$Tools),$tar,'usr/bin/*.dll','usr/sbin/debugfs.exe','usr/sbin/e2fsck.exe','usr/share/doc/e2fsprogs/NOTICE') $Stage $StopPath
    if($result.ExitCode){throw (Get-LauncherOfflineToolError $result "Could not extract $PackageName")}
}
function Invoke-LauncherImportPackage {
    param($Settings,[string]$DiskPath,[string]$Package,[LauncherImportEntry[]]$Entries,[string]$Work,[string]$Tools,[string]$StopPath)
    $stage=Join-Path ([IO.Path]::GetDirectoryName($DiskPath)) ('.session-recovery-'+[guid]::NewGuid().ToString('N'));[IO.Directory]::CreateDirectory($stage)|Out-Null
    $backupDir=Join-Path $stage 'sessions';$folder=Join-Path $backupDir $Package;[IO.Directory]::CreateDirectory($folder)|Out-Null;Protect-DiskBackupDirectory $backupDir
    $files=@{};$saved=[Collections.Generic.List[object]]::new();$prefix='data/'+$Package+'/'
    try{
        $index=0
        foreach($item in $Entries){
            if(-not $item.Path.StartsWith($prefix,[StringComparison]::Ordinal)){continue}
            $relative=$item.Path.Substring($prefix.Length);Assert-LauncherSessionRelativePath $relative
            if($relative -cmatch '^app_webview/Default/Cookies-(?:wal|shm|journal)$'){continue}
            if($relative -ceq 'shared_prefs/pref.xml' -and -not @($Entries|Where-Object Path -CEQ ($prefix+'shared_prefs/prefs.xml')).Count){$relative='shared_prefs/prefs.xml'}
            $entry=@{RelativePath=$relative;Kind=$(if($item.Type -eq '5'){'Directory'}elseif($item.Type -eq '2'){'Link'}else{'File'});Mode=$item.Mode;Length=0;Sha256='';BackupName='';Link=$item.Link}
            if($entry.Kind -eq 'Link'){Assert-LauncherSessionRelativePath $item.Link}
            if($entry.Kind -eq 'File'){
                $name=if($relative -ceq 'app_webview/Default/Cookies'){'Cookies'}elseif($relative -ceq 'shared_prefs/prefs.xml'){'prefs.xml'}elseif($relative -ceq 'files/appData/LocalStorage/appStorage.json'){'appStorage.json'}else{'f'+($index++).ToString('D6')+'.bin'}
                $target=Join-Path $folder $name;[IO.File]::Copy($item.Content,$target);$entry.BackupName=$name;$entry.Length=$item.Size;$entry.Sha256=$item.Hash
                if($name -in (Get-LauncherSessionFileNames)){$files[$name]=@{BackupName=$name;Length=$item.Size;Sha256=$item.Hash}}
            }
            $saved.Add($entry)
        }
        foreach($name in Get-LauncherSessionFileNames){if(-not $files[$name]){throw "Export has no $name for $Package."}}
        $cookiePrefix=$prefix+'app_webview/Default/Cookies';$wal=@($Entries|Where-Object Path -CEQ ($cookiePrefix+'-wal'))|Select-Object -First 1;$journal=@($Entries|Where-Object Path -CEQ ($cookiePrefix+'-journal'))|Select-Object -First 1
        $cookie=Join-Path $folder 'Cookies';$null=[LauncherSessionFiles]::ConsolidateCookies([IO.File]::ReadAllBytes($cookie),$(if($wal){[IO.File]::ReadAllBytes($wal.Content)}else{$null}),$(if($journal){[IO.File]::ReadAllBytes($journal.Content)}else{$null}),$cookie)
        $files.Cookies=@{BackupName='Cookies';Length=([IO.FileInfo]$cookie).Length;Sha256=(Get-FileHash -LiteralPath $cookie).Hash};foreach($entry in $saved){if($entry.RelativePath -ceq 'app_webview/Default/Cookies'){$entry.Length=$files.Cookies.Length;$entry.Sha256=$files.Cookies.Sha256}}
        $profile=ConvertFrom-AppDataAccountPreferences ([IO.File]::ReadAllText((Join-Path $folder 'prefs.xml')))
        $backup=@{Directory=$backupDir;Manifest=@{Version=4;Profile='StrictAssetAppDataV2';Apps=@{}}};$backup.Manifest.Apps[$Package]=@{Profile=$profile;Files=$files;Entries=$saved.ToArray()}
        $config=$Settings.Clone();$config.GamePackages=@($Package);$plan=New-LauncherSessionTemplatePlan $Settings ([int]$Settings.ImportCurrentId)
        $copy=Join-Path $stage 'data.vmdk';[IO.File]::Move($DiskPath,$copy)
        $null=Invoke-LauncherTargetedSessionRestore $config $copy $backup $plan $stage $StopPath
        Set-TemplateDiskHostUuid $copy $plan.DataUuid;[IO.File]::Move($copy,$DiskPath)
    }finally{Remove-LauncherSessionRecoveryStage $stage ([IO.Path]::GetDirectoryName($DiskPath))}
}
function Receive-LauncherVerifiedToolPackage {
    param([string]$Uri,[string]$Destination,[string]$Tools,[string]$Hash,[ValidateSet('SHA256','SHA512')][string]$Algorithm,[string]$StopPath)
    $expectedLength=if($Algorithm -eq 'SHA512'){128}else{64};if($Hash.Length -ne $expectedLength -or $Hash -notmatch '^[A-Fa-f0-9]+$'){throw 'Portable tool package checksum is invalid.'}
    $cache=Join-Path $Tools '.packages';Assert-LauncherManagedPath $cache $Tools;[IO.Directory]::CreateDirectory($cache)|Out-Null;Protect-DiskBackupDirectory $cache
    $cached=Join-Path $cache ($Algorithm.ToLowerInvariant()+'-'+$Hash.ToLowerInvariant()+'.pkg');$mutex=[Threading.Mutex]::new($false,('Local.Launcher.OfflinePackage.'+$Hash.Substring(0,32)));$held=$false;$part=''
    try{
        while(-not $held){if([IO.File]::Exists($StopPath)){throw [OperationCanceledException]::new('Portable tool preparation cancelled.')};try{$held=$mutex.WaitOne(250)}catch [Threading.AbandonedMutexException]{$held=$true}}
        if(-not [IO.File]::Exists($cached) -or (Get-FileHash -LiteralPath $cached -Algorithm $Algorithm).Hash -ine $Hash){
            $part=Join-Path $cache ('.package-'+[guid]::NewGuid().ToString('N'));Receive-LauncherOfflineToolFile $Uri $part $StopPath $Hash $Algorithm
            if((Get-FileHash -LiteralPath $part -Algorithm $Algorithm).Hash -ine $Hash){throw 'Portable tool package checksum did not match. The downloaded file was not used.'}
            if([IO.File]::Exists($cached)){[IO.File]::Replace($part,$cached,[NullString]::Value)}else{[IO.File]::Move($part,$cached)};$part=''
        }
        [IO.File]::Copy($cached,$Destination,$true)
    }finally{if($part -and [IO.File]::Exists($part)){[IO.File]::Delete($part)};if($held){$mutex.ReleaseMutex()};$mutex.Dispose()}
}
function Invoke-LauncherAppDataExport {
    param($Settings,[string]$StopPath)
    $Config=$Settings;Assert-LauncherAppDataInstancesClosed $Settings 'exporting app data';$directory=Get-LauncherConfigRoot $Settings.ConfigFilePath;$paths=Get-LauncherRunPaths $directory;$mutex=[Threading.Mutex]::new($false,$paths.MutexName);$held=$false;$work=''
    try{
        try{$held=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$held=$true};if(-not $held){throw 'Stop the launcher before exporting app data.'}
        $ids=@(Get-LauncherBackedUpIds $Settings|Where-Object{$Settings.ExcludedLdPlayerIds -notcontains $_});if(-not $ids.Count){throw 'No included native backup is available.'}
        $work=Join-Path $directory ('.native-export-'+[guid]::NewGuid().ToString('N'));[IO.Directory]::CreateDirectory($work)|Out-Null;Protect-DiskBackupDirectory $work
        $map=@{};$token=[guid]::NewGuid().ToString('N')
        foreach($id in $ids){
            $backup=Get-DiskBackupEntry $Settings $id;$layout=Assert-LauncherNativeArchive $Settings $backup.ArchivePath $work $StopPath;$one=Join-Path $work "$id";[IO.Directory]::CreateDirectory($one)|Out-Null
            $source=$backup.ArchivePath;$offset=[long]$layout.DataOffset;$length=[long]$layout.DataLength
            if($offset -lt 0){$result=Invoke-LauncherOfflineTool (Get-LauncherNativeArchiveTool $Settings) @('e','-y',('-o'+$one),'--',$source,'data.vmdk') $one $StopPath 900;if($result.ExitCode){throw 'Could not read app data from the native backup.'};$source=Join-Path $one 'data.vmdk';$offset=-1}
            $disk=if($offset -ge 0){[LauncherOfflineDisk]::new($source,$offset,$length)}else{[LauncherOfflineDisk]::new($source)};$accounts=@{}
            try{foreach($package in $Settings.GamePackages){$cookie=Join-Path $one ('cookie-'+[array]::IndexOf($Settings.GamePackages,$package));$prefix='data/'+$package+'/app_webview/Default/Cookies';$session=[LauncherSessionFiles]::ConsolidateCookies($disk.TryRead($prefix),$disk.TryRead($prefix+'-wal'),$disk.TryRead($prefix+'-journal'),$cookie);$accounts[$package]=@{Session=$session;Missing=@();Profile=$backup.Manifest.Apps.$package.Profile}}}finally{$disk.Dispose()}
            $temporary=$Settings.Clone();$temporary.ConfigFilePath=Join-Path $one 'config/config.ini';$temporary.StopFilePath=$StopPath
            Save-LauncherExportSessionBackup $temporary $id @{'data.vmdk'=$source;NativeDataOffset=$offset;NativeDataLength=$length} $accounts
            $map[$id]=Get-LauncherLegacySessionBackupEntry $temporary $id -Verify
        }
        $script:NativeExportBackups=@{Token=$token;Entries=$map};$exportSettings=$Settings.Clone();$exportSettings.NativeExportToken=$token
        return (Invoke-LauncherLegacyAppDataExport $exportSettings $StopPath)
    }finally{$script:NativeExportBackups=$null;if($work){Assert-LauncherManagedPath $work $directory;if([IO.Directory]::Exists($work)){[IO.Directory]::Delete($work,$true)}};if($held){$mutex.ReleaseMutex()};$mutex.Dispose()}
}
function Get-LauncherOfflineDownloadUris {
    param([string]$Uri)
    foreach($base in @('https://mirrors.kernel.org/sourceware/cygwin/','https://mirrors.sonic.net/cygwin/','https://cygwin.osuosl.org/','https://www.mirrorservice.org/sites/sourceware.org/pub/cygwin/')){
        if($Uri.StartsWith($base,[StringComparison]::OrdinalIgnoreCase)){
            $path=$Uri.Substring($base.Length)
            return @('https://mirrors.sonic.net/cygwin/'+$path; 'https://cygwin.osuosl.org/'+$path; 'https://www.mirrorservice.org/sites/sourceware.org/pub/cygwin/'+$path)
        }
    }
    return @($Uri)
}
function Get-LauncherOfflineDownloadTimeout {return 300}
function Complete-LauncherUiAppDataExport {
    $task=$Ui.ExportTask;if(-not $task -or $task.Completing){return}
    foreach($entry in @($task.Worker.Streams.Information.ReadAll())){if($entry.MessageData){Add-LauncherUiLog ([string]$entry.MessageData+"`r`n")}}
    if(-not $task.Handle.IsCompleted){return}
    $task.Completing=$true
    try{
        $result=@($task.Worker.EndInvoke($task.Handle))
        if($task.Worker.Streams.Error.Count){throw $task.Worker.Streams.Error[0].Exception}
        if(-not $result.Count -or -not $result[-1].Directory){throw 'The exporter returned no completed output folder.'}
        $export=$result[-1];$message="Exported $($export.Apps) apps from $($export.Emulators) emulators.`r`n$($export.Directory)"
        Add-LauncherUiLog ($message+"`r`n")
        Show-LauncherAppDataNotice $message 'App-data export complete'
    }catch{
        $cancelled=[IO.File]::Exists($task.StopPath)
        $message=if($cancelled){'App-data export cancelled. Partial output is kept and marked incomplete in export.json.'}else{'App-data export did not finish: '+$_.Exception.Message}
        Add-LauncherUiLog ($message+"`r`n")
        if(-not $cancelled){Show-LauncherAppDataNotice $message 'App-data export' -Failure}
    }finally{
        $task.Worker.Dispose();if([IO.File]::Exists($task.StopPath)){[IO.File]::Delete($task.StopPath)}
        $Ui.ExportTask=$null;Set-LauncherUiProperty $Ui.ExportData Text 'Export app data';Set-LauncherUiProperty $Ui.ExportData Enabled $true
    }
}
function Assert-LauncherImportEmulatorsClosed {
    param($Settings)
    Assert-LauncherAppDataInstancesClosed $Settings 'importing app data'
}
function Start-LauncherUiAppDataImport {
    if($Ui.RenewTask){throw 'Wait for emulator renewal to finish or cancel it first.'}

    if($Ui.AccountFormTask){throw 'Wait for account form filling to finish or cancel it first.'}

    if($Ui.ImportTask){[IO.File]::WriteAllText($Ui.ImportTask.StopPath,'stop');Set-LauncherUiProperty $Ui.ImportData Text 'Cancelling import...';return}
    if($Ui.ExportTask -or ($Ui.Process -and -not $Ui.Process.HasExited) -or (Test-LauncherRunning $Ui.Directory) -or $Ui.ForceClosePending -or $Ui.ForceCloseTask -or $Ui.ArrangeTask){throw 'Stop other launcher operations before importing.'}
    $settings=Read-FlowConfig $Ui.ConfigPath;$reset=Get-LauncherResetSettings $Ui.ConfigPath;foreach($key in $reset.Keys){$settings[$key]=$reset[$key]};$settings.ImportOfflineActive=$true
    Assert-LauncherRenewalFinished $settings
    Assert-LauncherImportEmulatorsClosed $settings
    $dialog=[Windows.Forms.FolderBrowserDialog]::new();$dialog.Description='Select the completed app-data-export folder';$dialog.SelectedPath=$Ui.Directory
    try{if($dialog.ShowDialog($Ui.Form) -ne [Windows.Forms.DialogResult]::OK){return};$selected=$dialog.SelectedPath}finally{$dialog.Dispose()}
    $plan=Get-LauncherAppImportPlan $settings $selected
    $Config=$settings;$pendingPath=Join-Path $Ui.Directory 'launcher-import.pending.json'
    if([IO.File]::Exists($pendingPath)){
        $pending=ConvertFrom-Json ([IO.File]::ReadAllText($pendingPath));if($pending.ExportDirectory -ine $plan.Directory -or $pending.ManifestHash -ine $plan.ManifestHash){throw 'Select the original export for the incomplete import.'}
        foreach($row in $plan.Plans){$saved=@($pending.Plans|Where-Object{$_.SourceId -eq $row.SourceId});if($saved.Count -ne 1){throw 'Saved import mapping is incomplete.'};$row.TargetId=[int]$saved[0].TargetId}
    }else{$inventory=Get-LauncherResetInventory;if(-not $inventory.ContainsKey(0)){throw 'LDPlayer 0 must exist as the import template.'};Set-LauncherImportTargetIds $settings $plan $inventory}
    if($plan.Recovered){Add-LauncherUiLog "Recovered the old export: all archives verified. Its existing folder name was kept.`r`n"}
    $first=$plan.Plans[0].TargetId;$last=$plan.Plans[-1].TargetId
    $message="Import $($plan.Plans.Count) emulators as IDs $first-$last from LDPlayer 0?`r`n`r`nExisting emulators and the selected export are kept. Saved backups, excluded IDs and queues will be reset. All emulators must stay closed."
    if([Windows.Forms.MessageBox]::Show($Ui.Form,$message,'Import app data',[Windows.Forms.MessageBoxButtons]::YesNo,[Windows.Forms.MessageBoxIcon]::Warning) -ne [Windows.Forms.DialogResult]::Yes){return}
    $text=[IO.File]::ReadAllText($Ui.LauncherPath);$marker=':LAUNCHER_'+'POWERSHELL';$tokens=$null;$errors=$null;$ast=[Management.Automation.Language.Parser]::ParseInput($text.Substring($text.LastIndexOf($marker)+$marker.Length),[ref]$tokens,[ref]$errors);if($errors.Count){throw 'The import worker could not be prepared.'}
    $definitions=$ast.FindAll({param($node)$node -is [Management.Automation.Language.FunctionDefinitionAst]},$true).Extent.Text -join "`n"
    $worker=[Management.Automation.PowerShell]::Create();$stop=Join-Path ([IO.Path]::GetTempPath()) ('launcher-import-'+[guid]::NewGuid().ToString('N')+'.stop')
    try{$null=$worker.AddScript('param($Definitions,$Settings,$Selected,$Stop) $ErrorActionPreference="Stop";. ([scriptblock]::Create($Definitions));Invoke-LauncherAppDataImport $Settings $Selected $Stop').AddArgument($definitions).AddArgument($settings).AddArgument($selected).AddArgument($stop);$handle=$worker.BeginInvoke();$Ui.ImportTask=@{Worker=$worker;Handle=$handle;StopPath=$stop};Set-LauncherUiProperty $Ui.ImportData Text 'Cancel import';$Ui.Tabs.SelectedTab=$Ui.LogTab;Update-LauncherUi}catch{$worker.Dispose();throw}
}
function New-LauncherImportInstance {
    param($Settings,$Row,[string]$Token)
    $Config=$Settings;$id=[int]$Row.TargetId;$vms=Join-Path $Settings.LdPlayerInstallPath 'vms'
    $target=Join-Path $vms "leidian$id";$targetConfig=Join-Path $vms "config\leidian$id.config"
    $receiptPath=Join-Path $vms ".launcher-import-created-$id.json";$ownerName='.launcher-import-owner.json'
    foreach($path in @($target,$targetConfig,$receiptPath)){Assert-LauncherManagedPath $path $vms}
    $tag="launcher-import-$Token-$id";$receipt=$null
    if([IO.File]::Exists($receiptPath)){
        $receipt=ConvertFrom-Json ([IO.File]::ReadAllText($receiptPath))
        if($receipt.Token -cne $Token -or $receipt.TargetId -ne $id -or $receipt.SourceId -ne $Row.SourceId -or $receipt.NativeId -lt 1){throw 'Native import creation receipt belongs to another operation.'}
    }else{
        $inventory=Assert-LauncherResetClosed;$candidates=@()
        foreach($candidate in $inventory.Keys){
            $path=Join-Path $vms "config\leidian$candidate.config";Assert-LauncherManagedPath $path $vms
            if([IO.File]::Exists($path)){$value=ConvertFrom-Json ([IO.File]::ReadAllText($path));if($value.'statusSettings.playerName' -ceq $tag){$candidates+=,[int]$candidate}}
        }
        if(-not $candidates.Count){
            if([IO.Directory]::Exists($target) -or [IO.File]::Exists($targetConfig) -or $inventory.ContainsKey($id)){throw "Import target $id is already occupied. No existing emulator was overwritten."}
            $before=@($inventory.Keys);$nativeError=$null
            Write-Host "Creating a fresh native instance for LDPlayer $id..."
            try{$null=Invoke-LauncherResetNative @('add','--name',$tag)}catch{
                if($_.Exception.Data['NativeCommand'] -cne 'add' -or [int]$_.Exception.Data['NativeExitCode'] -le 0 -or $_.Exception.Data['NativeDiagnosticError']){throw};$nativeError=$_.Exception
            }
            $inventory=Assert-LauncherResetClosed;$candidates=@($inventory.Keys|Where-Object{$before -notcontains $_}|ForEach-Object{[int]$_})
            if($candidates.Count -ne 1){throw 'LDPlayer did not register exactly one fresh native instance. Existing instances were kept.'}
            if($nativeError){Write-Host "LDPlayer add returned exit $($nativeError.Data['NativeExitCode']); validating its newly created instance before applying template files."}
        }
        if($candidates.Count -ne 1 -or $candidates[0] -le 0){throw 'The fresh native instance could not be identified uniquely.'}
        $nativeId=[int]$candidates[0];$nativeConfig=Join-Path $vms "config\leidian$nativeId.config";Assert-LauncherManagedPath $nativeConfig $vms
        $value=ConvertFrom-Json ([IO.File]::ReadAllText($nativeConfig));if($value.'statusSettings.playerName' -cne $tag){throw 'The newly registered instance does not match the import creation tag.'}
        foreach($name in @('data.vmdk','sdcard.vmdk')){$path=Join-Path $vms "leidian$nativeId\$name";Assert-LauncherManagedPath $path $vms;$null=Get-TemplateDiskDescriptor $path}
        $receipt=@{Token=$Token;SourceId=$Row.SourceId;TargetId=$id;NativeId=$nativeId};Write-TemplateStageManifest $receiptPath $receipt
    }
    $nativeId=[int]$receipt.NativeId;$nativeDirectory=Join-Path $vms "leidian$nativeId";$nativeConfig=Join-Path $vms "config\leidian$nativeId.config"
    foreach($path in @($nativeDirectory,$nativeConfig)){Assert-LauncherManagedPath $path $vms}
    if($nativeId -ne $id -and [IO.Directory]::Exists($nativeDirectory) -and [IO.Directory]::Exists($target)){throw 'Both native and reserved import directories exist. Neither instance was overwritten.'}
    $working=if([IO.Directory]::Exists($nativeDirectory)){$nativeDirectory}else{$target};$owner=Join-Path $working $ownerName;Assert-LauncherManagedPath $owner $vms
    if([IO.File]::Exists($owner)){
        $owned=ConvertFrom-Json ([IO.File]::ReadAllText($owner));if($owned.Token -cne $Token -or $owned.TargetId -ne $id){throw 'The fresh native directory belongs to another import.'}
    }elseif($working -ieq $nativeDirectory){
        $value=ConvertFrom-Json ([IO.File]::ReadAllText($nativeConfig));if($value.'statusSettings.playerName' -cne $tag){throw 'The native directory no longer matches its import tag.'}
        Write-TemplateStageManifest $owner @{Token=$Token;SourceId=$Row.SourceId;TargetId=$id}
    }else{throw 'The moved native directory has no valid import owner.'}
    if($nativeId -ne $id){
        if([IO.Directory]::Exists($nativeDirectory)){[IO.Directory]::Move($nativeDirectory,$target)}
        if([IO.File]::Exists($nativeConfig)){
            if([IO.File]::Exists($targetConfig)){throw 'Both native and reserved import configurations exist. Neither was overwritten.'}
            $value=ConvertFrom-Json ([IO.File]::ReadAllText($nativeConfig));if($value.'statusSettings.playerName' -cne $tag){throw 'The native config no longer matches the import tag.'}
            [IO.File]::Move($nativeConfig,$targetConfig)
        }
        if(-not [IO.File]::Exists($targetConfig)){throw 'The reserved import configuration is missing.'}
        Write-Host "Assigned fresh native instance $nativeId to reserved ID $id. Existing emulator IDs were kept."
    }
    if($null -eq $script:ResetNativeIds){$script:ResetNativeIds=@{}};$script:ResetNativeIds[$id]=$true
}
function Invoke-LauncherAppDataImport {
    param($Settings,[string]$ExportDirectory,[string]$StopPath)
    $Config=$Settings;$Config.StopFilePath=$StopPath;$Config.ImportOfflineActive=$true;$directory=(Get-LauncherConfigRoot $Settings.ConfigFilePath)
    $paths=Get-LauncherRunPaths $directory;$run=[Threading.Mutex]::new($false,$paths.MutexName);$reset=[Threading.Mutex]::new($false,$Settings.ResetMutexName);$commit=[Threading.Mutex]::new($false,($Settings.RestoreMutexName+'-NewInstance'));$held=@($false,$false,$false)
    $journalPath=Join-Path $directory 'launcher-import.pending.json';$journal=$null;$stage=''
    try{
        $index=0;foreach($mutex in @($run,$reset,$commit)){try{$held[$index]=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$held[$index]=$true};if(-not $held[$index]){throw 'Another launcher operation is active. Import did not start.'};$index++}
        Initialize-OfflineDiskNative
        $plan=Get-LauncherAppImportPlan $Settings $ExportDirectory
        if([IO.File]::Exists($journalPath)){
            $journal=ConvertFrom-Json ([IO.File]::ReadAllText($journalPath))
            if($journal.Version -notin @(1,2) -or $journal.ExportDirectory -ine $plan.Directory -or $journal.ManifestHash -ine $plan.ManifestHash -or $journal.Token -notmatch '^[a-f0-9]{32}$'){throw 'A different import is incomplete. Select its original export to resume.'}
            foreach($row in $plan.Plans){$saved=@($journal.Plans|Where-Object{$_.SourceId -eq $row.SourceId});if($saved.Count -ne 1){throw 'The saved import mapping differs from the export.'};$row.TargetId=[int]$saved[0].TargetId}
        }else{
            Assert-LauncherImportEmulatorsClosed $Settings;$initial=Get-LauncherResetInventory
            if(-not $initial.ContainsKey(0)){throw 'LDPlayer 0 must exist as the import template.'}
            Set-LauncherImportTargetIds $Settings $plan $initial
            if([IO.File]::Exists($Settings.ResetPendingPath)){throw 'A reset is incomplete. Finish or clear it before importing.'}
            $journal=@{Version=2;Token=[guid]::NewGuid().ToString('N');ExportDirectory=$plan.Directory;ManifestHash=$plan.ManifestHash;Plans=$plan.Plans;ExistingIds=@($initial.Keys|Sort-Object);Phase='Preflight';StateCleared=$false}
        }
        $null=Assert-LauncherResetClosed;Assert-LauncherImportEmulatorsClosed $Settings;Test-LauncherResetBackup
        $existing=Get-LauncherResetInventory
        if($journal.Version -eq 1){$originalIds=@(0)}else{$originalIds=@($journal.ExistingIds|ForEach-Object{[int]$_})}
        foreach($id in $originalIds){if(-not $existing.ContainsKey([int]$id)){throw "Existing emulator $id disappeared during the import. Import was paused."}}
        Write-LauncherImportPhase 'Preparing offline import tools'
        $tools=Initialize-LauncherOfflineImportTools $Settings $StopPath
        if($tools -isnot [string] -or [string]::IsNullOrWhiteSpace($tools) -or -not [IO.Directory]::Exists($tools)){throw 'Offline tool setup returned no valid tools folder. Saved backups were not reset.'}
        if([string]::IsNullOrWhiteSpace([string]$Settings.RestoreStateDirectory)){throw 'The import recovery folder is missing from the worker settings. Saved backups were not reset.'}
        $stage=Join-Path $Settings.RestoreStateDirectory ('import-'+$journal.Token);Assert-LauncherManagedPath $stage $directory;$null=[IO.Directory]::CreateDirectory($stage);Protect-DiskBackupDirectory $stage
        $entries=@{}
        $alreadyDone=@{};foreach($completed in $journal.Plans){if($completed.Done){$alreadyDone[[int]$completed.TargetId]=$true}}
        foreach($row in $plan.Plans){
            if($alreadyDone.ContainsKey([int]$row.TargetId)){continue}
            foreach($app in $row.Apps){
            Write-LauncherImportPhase ("Checking export $($row.SourceId) / $($app.Package)")
            Assert-LauncherResetContinue
            $lock=[IO.File]::Open($app.Archive,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
            try{
                if((Get-FileHash -LiteralPath $app.Archive).Hash -ine $app.Hash){throw "Export $($row.SourceId) / $($app.Package) failed archive verification. No reset was performed."}
                $work=Join-Path $stage "$($row.TargetId)-$($app.Package)";Assert-LauncherManagedPath $work $stage
                if([IO.Directory]::Exists($work)){foreach($item in @(Get-ChildItem -LiteralPath $work -Recurse -Force)){Assert-LauncherManagedPath $item.FullName $stage};[IO.Directory]::Delete($work,$true)}
                $null=[IO.Directory]::CreateDirectory($work);$entries["$($row.TargetId)/$($app.Package)"]=[LauncherImportArchive]::Prepare($app.Archive,$app.Package,$work,$StopPath)
            }finally{$lock.Dispose()}
        }}
        $sourceLocks=[Collections.Generic.List[object]]::new()
        try{
            $template=Get-LauncherResetTemplateFiles $Settings;foreach($file in $template.Files){$sourceLocks.Add([IO.File]::Open($file,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read))}
            foreach($package in $Settings.GamePackages){$reader=[LauncherOfflineDisk]::new($template.DataFile);try{$null=$reader.ImportOwners($package)}finally{$reader.Dispose()}}
            $templateRepaired=$false;$preflight=''
            if(-not [IO.File]::Exists($journalPath)){Write-TemplateStageManifest $journalPath $journal}
            if(-not $journal.StateCleared){Assert-LauncherImportEmulatorsClosed $Settings;Assert-LauncherResetContinue;Write-Host 'Export and template validated. Resetting saved backups, exclusions and queues...';Clear-LauncherResetState;Set-LauncherConfigValues $Settings.ConfigFilePath @{ExcludedLdPlayerIds='0';ResetInstanceCount=[string]$plan.Plans.Count} -Automatic;$journal.StateCleared=$true;$journal.Phase='Importing';Write-TemplateStageManifest $journalPath $journal}
            $script:ResetNativeIds=@{}
            foreach($row in $journal.Plans){
                Assert-LauncherResetContinue;Assert-LauncherImportEmulatorsClosed $Settings
                $id=[int]$row.TargetId;$target=Join-Path $Settings.LdPlayerInstallPath "vms\leidian$id";$owner=Join-Path $target '.launcher-import-owner.json';Assert-LauncherManagedPath $owner (Join-Path $Settings.LdPlayerInstallPath 'vms')
                $reservation=Join-Path $Settings.LdPlayerInstallPath ("vms\.launcher-import-reserved-$id.json");Assert-LauncherManagedPath $reservation (Join-Path $Settings.LdPlayerInstallPath 'vms')
                if($journal.Version -ge 2 -and $row.Phase -in @('Pending','Creating')){
                    $row.Phase='Creating';Write-TemplateStageManifest $journalPath $journal
                    New-LauncherImportInstance $Settings $row $journal.Token
                    $row.Phase='Copying';Write-TemplateStageManifest $journalPath $journal
                }
                if([IO.Directory]::Exists($target)){
                    if(-not [IO.File]::Exists($owner) -and $row.Phase -eq 'Creating' -and [IO.File]::Exists($reservation)){
                        $reserved=ConvertFrom-Json ([IO.File]::ReadAllText($reservation))
                        $nativeConfig=Join-Path $Settings.LdPlayerInstallPath "vms\config\leidian$id.config";Assert-LauncherManagedPath $nativeConfig (Join-Path $Settings.LdPlayerInstallPath 'vms')
                        $native=ConvertFrom-Json ([IO.File]::ReadAllText($nativeConfig))
                        if($reserved.Token -cne $journal.Token -or $reserved.SourceId -ne $row.SourceId -or $reserved.TargetId -ne $id -or $native.'statusSettings.playerName' -cne "LDPlayer-$id"){throw "The partial native instance $id does not match this import's reservation. Its files were kept."}
                        foreach($name in @('data.vmdk','sdcard.vmdk')){$nativeDisk=Join-Path $target $name;Assert-LauncherManagedPath $nativeDisk (Join-Path $Settings.LdPlayerInstallPath 'vms');$null=Get-TemplateDiskDescriptor $nativeDisk}
                        Write-TemplateStageManifest $owner @{Token=$journal.Token;SourceId=$row.SourceId;TargetId=$id}
                    }
                    if(-not [IO.File]::Exists($owner) -or (ConvertFrom-Json ([IO.File]::ReadAllText($owner))).Token -cne $journal.Token){throw "LDPlayer $id is not owned by this import. Its files were left unchanged."}
                    if($row.Done){foreach($name in @('data.vmdk','sdcard.vmdk','leidian.vbox')){if((Get-FileHash -LiteralPath (Join-Path $target $name)).Hash -ine $row.Hashes.$name){throw "Imported LDPlayer $id was changed after verification. It was left unchanged."}};continue}
                    $script:ResetNativeIds[$id]=$true
                }else{
                    if($journal.Version -ge 2){throw "The reserved import instance $id is missing. Its saved progress was kept."}
                    $row.Phase='Creating';Write-TemplateStageManifest $journalPath $journal
                    Write-TemplateStageManifest $reservation @{Token=$journal.Token;SourceId=$row.SourceId;TargetId=$id}
                    $null=New-LauncherNativeResetInstance $id;Write-TemplateStageManifest $owner @{Token=$journal.Token;SourceId=$row.SourceId;TargetId=$id}
                }
                Write-Host "Import $($row.SourceId) -> LDPlayer $id : copying template 0, root OFF."
                Write-LauncherImportPhase ("LDPlayer $id : copying template 0")
                Copy-LauncherResetInstanceFiles $id
                $identityPlan=New-LauncherSessionTemplatePlan $Settings $id
                Set-TemplateDiskHostUuid (Join-Path $target 'data.vmdk') $identityPlan.DataUuid
                Set-TemplateDiskHostUuid (Join-Path $target 'sdcard.vmdk') $identityPlan.SdUuid
                Write-ReplacementTextFile (Join-Path $target 'leidian.vbox') $identityPlan.VmText (Join-Path $Settings.LdPlayerInstallPath 'vms')
                Write-ReplacementTextFile (Join-Path $Settings.LdPlayerInstallPath "vms\config\leidian$id.config") $identityPlan.ConfigText (Join-Path $Settings.LdPlayerInstallPath 'vms')
                if($templateRepaired){
                    Write-Host "LDPlayer $id : applying the verified template repair to this new copy only."
                    [LauncherOfflineDisk]::ApplyEditablePartition((Join-Path $target 'data.vmdk'),$preflight,$StopPath)
                }
                foreach($package in $Settings.GamePackages){
                    $Settings.ImportCurrentId=$id
                    Assert-LauncherResetContinue;$null=Assert-LauncherResetClosed
                    Write-Host "Import $($row.SourceId) -> LDPlayer $id / $package : restoring and verifying app data..."
                    Invoke-LauncherImportPackage $Settings (Join-Path $target 'data.vmdk') $package $entries["$id/$package"] (Join-Path $stage "$id-$package") $tools $StopPath
                }
                $hashes=@{};foreach($name in @('data.vmdk','sdcard.vmdk','leidian.vbox')){$hashes[$name]=(Get-FileHash -LiteralPath (Join-Path $target $name)).Hash}
                $row.Hashes=$hashes;$row.Done=$true;$row.Phase='Verified';Write-TemplateStageManifest $journalPath $journal
                if([IO.File]::Exists($reservation)){[IO.File]::Delete($reservation)}
                $createdReceipt=Join-Path $Settings.LdPlayerInstallPath ("vms\.launcher-import-created-$id.json");Assert-LauncherManagedPath $createdReceipt (Join-Path $Settings.LdPlayerInstallPath 'vms');if([IO.File]::Exists($createdReceipt)){[IO.File]::Delete($createdReceipt)}
                Write-Host "LDPlayer $id import verified."
            }
            $inventory=Assert-LauncherResetClosed
            $expectedIds=@(@($originalIds)+@($journal.Plans.TargetId)|Sort-Object -Unique)
            if((($inventory.Keys|Sort-Object) -join ',') -cne ($expectedIds -join ',')){throw 'The final instance list differs from the existing IDs plus the reserved import IDs.'}
            $journal.Phase='Complete';Write-TemplateStageManifest (Join-Path $directory 'last-app-data-import.json') $journal
            foreach($item in @(Get-ChildItem -LiteralPath $stage -Recurse -Force)){Assert-LauncherManagedPath $item.FullName $directory};[IO.Directory]::Delete($stage,$true)
            [IO.File]::Delete($journalPath)
            return @{Emulators=$plan.Plans.Count;Apps=$plan.Plans.Count*$Settings.GamePackages.Count;Directory=$plan.Directory}
        }finally{foreach($lock in $sourceLocks){$lock.Dispose()}}
    }finally{for($i=2;$i -ge 0;$i--){$mutex=@($run,$reset,$commit)[$i];if($held[$i]){$mutex.ReleaseMutex()};$mutex.Dispose()}}
}
function Update-LauncherUiAppDataExport {
    Complete-LauncherUiAppDataExport
    Complete-LauncherUiAppDataImport
    if(-not $Ui.ExportData){return}
    $active=[bool]($Ui.ExportTask -or $Ui.ImportTask)
    Set-LauncherUiProperty $Ui.ExportData Enabled ([bool]($active -or (-not ($Ui.Process -and -not $Ui.Process.HasExited) -and -not (Test-LauncherRunning $Ui.Directory) -and -not $Ui.ForceClosePending -and -not $Ui.ForceCloseTask -and -not $Ui.ArrangeTask)))
    if($active){
        foreach($name in @('Start','Save','Reload','Reset','ResetCount','SkipRepair','ForceClose','StopClose','Arrange','Stop')){Set-LauncherUiProperty $Ui[$name] Enabled $false}
        Set-LauncherUiProperty $Ui.Settings ReadOnly $true;Set-LauncherUiProperty $Ui.ServerLinks ReadOnly $true
        Set-LauncherUiProperty $Ui.Status Text 'Exporting app data from saved backups'
        Set-LauncherUiProperty $Ui.Workers Text 'Workers: stopped during app-data export'
    }
    if($Ui.ImportData){Set-LauncherUiProperty $Ui.ImportData Enabled ([bool]($Ui.ImportTask -or (-not $active -and $Ui.ExportData.Enabled)))}
    if($Ui.ImportTask){Set-LauncherUiProperty $Ui.ExportData Enabled $false;Set-LauncherUiProperty $Ui.Status Text $(if($Ui.ImportTask.Phase){$Ui.ImportTask.Phase}else{'Importing app data - all emulators must remain closed'});Set-LauncherUiProperty $Ui.Workers Text 'Workers: automation paused; offline import active'}
}
function Get-LauncherImportNativeInventory {
    $listing=Invoke-LauncherResetNative @('list2') -TimeoutSeconds 30
    $map=@{}
    foreach($line in ($listing -split '\r?\n')){
        if(-not $line.Trim()){continue}
        if($line.Trim() -notmatch '^(\d+),(.*?),(-?\d+),(-?\d+),([01]),(-?\d+),(-?\d+)(?:,(\d+),(\d+),(\d+))?$'){throw 'LDPlayer returned an incomplete instance list. Reset was stopped.'}
        $id=[int]$Matches[1]
        if($map.ContainsKey($id)){throw 'LDPlayer returned duplicate instance IDs. Reset was stopped.'}
        $map[$id]=@{Id=$id;Running=($Matches[5] -eq '1' -or [long]$Matches[3] -gt 0 -or [long]$Matches[4] -gt 0 -or [long]$Matches[6] -gt 0 -or [long]$Matches[7] -gt 0)}
    }
    return $map
}

function Assert-LauncherAppDataInstancesClosed {
    param($Settings,[string]$Action='continuing')
    $Config=$Settings;$Config.ImportOfflineActive=$true
    Initialize-OfflineDiskNative
    try{[LauncherOfflineSession]::AssertAllClosed()}catch{throw ("Close all running LDPlayer instances before $Action, including LDPlayer 0. No import/export files were changed.")}
    $inventory=Get-LauncherResetInventory
    $running=@($inventory.Keys|Where-Object{$inventory[$_].Running}|Sort-Object)
    if($running.Count){throw ("Close all running LDPlayer instances before $Action. Running IDs: "+($running -join ', ')+'. No import/export files were changed.')}
}

function Invoke-LauncherOfflineTool {
    param([string]$File,[string[]]$Arguments,[string]$Directory,[string]$StopPath,[int]$Timeout=300)
    $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=$File;$info.Arguments=(@($Arguments|ForEach-Object{ConvertTo-NativeArgument $_}) -join ' ')
    $info.WorkingDirectory=$Directory;$info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
    $info.EnvironmentVariables['PATH']=[IO.Path]::GetDirectoryName($File)+';'+$env:PATH;$info.EnvironmentVariables['LC_ALL']='C.UTF-8'
    $process=[Diagnostics.Process]::new();$process.StartInfo=$info
    try{
        if(-not $process.Start()){throw 'The offline filesystem tool could not start.'}
        $output=$process.StandardOutput.ReadToEndAsync();$errors=$process.StandardError.ReadToEndAsync();$watch=[Diagnostics.Stopwatch]::StartNew()
        while(-not $process.WaitForExit(100)){
            if([IO.File]::Exists($StopPath)){try{$process.Kill();$process.WaitForExit()}catch{};throw [OperationCanceledException]::new('Import stopped. The incomplete copy remains blocked from normal startup.')}
            if($watch.Elapsed.TotalSeconds -gt $Timeout){try{$process.Kill();$process.WaitForExit()}catch{};throw 'The offline filesystem operation timed out. Import remains incomplete.'}
        }
        return @{ExitCode=$process.ExitCode;Output=$output.GetAwaiter().GetResult();Error=$errors.GetAwaiter().GetResult()}
    }finally{$process.Dispose()}
}
function Get-LauncherImportFailureMessage {
    param($Failure)
    $exception=$Failure.Exception
    if(-not $exception){return [string]$Failure}
    while($exception.InnerException){$exception=$exception.InnerException}
    return [string]$exception.Message
}
function Remove-LauncherQueueItem {
    param([string]$Path,[string]$Root,[string]$Keep='')
    $full=[IO.Path]::GetFullPath($Path);$boundary=[IO.Path]::GetFullPath($Root).TrimEnd('\')+'\'
    if(-not $full.StartsWith($boundary,[StringComparison]::OrdinalIgnoreCase)){throw 'Queue cleanup target is outside its expected folder.'}
    Assert-LauncherManagedPath $full $Root
    if($Keep -and $full -ieq [IO.Path]::GetFullPath($Keep)){return}
    if([IO.Directory]::Exists($full)){
        foreach($child in @(Get-ChildItem -LiteralPath $full -Force)){Remove-LauncherQueueItem $child.FullName $Root $Keep}
        if(-not $Keep -or -not ([IO.Path]::GetFullPath($Keep)).StartsWith($full.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)){[IO.Directory]::Delete($full,$false)}
    }elseif([IO.File]::Exists($full)){[IO.File]::Delete($full)}
}

function Select-EmulatorPoolMonitorCandidate {
    param($Candidates,[int]$LastId)
    if(-not $Candidates.Count){return $null}
    if(Test-EmulatorPoolReplacementQueued $Candidates[0]){return $Candidates[0]}
    $next=@($Candidates|Where-Object{$_.Id -gt $LastId})|Select-Object -First 1
    if($next){return $next}
    return $Candidates[0]
}
function Reset-InstanceRestorationRuntime {
    $script:EarlyDisconnectTracking=@{};$script:EarlyDisconnectRestorationPending=$null
    $script:PendingInstanceRestoration=$false;$script:PendingEmulatorRestore=$null
    $script:PendingRecoveryKind=$null;$script:PendingRecoveryReason=$null;$script:PackageCheckRestartPending=$false
    $script:ActiveInstanceRestorationToken=$null
    $script:NoRootAdbCheckedBoot=0;$script:NoRootReadyBoot=0;$script:RequiredAppsCheckedKey=$null
    $script:CurrentEmulatorInstance=$null;$script:StartupFailureCount=0;$script:VpnVerifiedBoot=0
    $script:EmulatorUptimeProcessId=0;$script:FlowTimeoutCounts=@{}
    $script:HybridApps=$null;$script:HybridBoot=0;$script:HybridCapture=$null;$script:HybridPresenceSamples=$null
    $script:AppWindowSnapshotTicks=0;$script:NoRootCrashCheckTicks=0;$script:PoolPendingRecovery=$null
    $script:PoolAppState=$null;$script:GameLinkSentAt=@{}
    Reset-AppCrashTracking;Reset-PackageCheckRecovery;Clear-ProcessCheckCache
    $script:VpnConnectionFailureCount=0;$script:VpnFailureBoot=0;$script:VpnRestartPending=$false
    $script:PiaReaderBoot=0;$script:PiaReaderPath=$null;$script:PiaVerifiedGroup=$null;$script:PiaRejected=@{};$script:PiaRecoveryPending=$false;$script:PiaRecoveryBoot=0;$script:PiaSelectedLocation=$null;$script:PiaPendingProtected=$null;$script:PiaCaptureRetryBoot=0;$script:PiaOpeningState=$null
    $script:HybridForceJoinAfterRecovery=$true
}

function Get-EmulatorPoolMonitorCandidates {
    param($Records,[datetime]$Now=[datetime]::UtcNow)
    $eligible=@($Records|Where-Object{-not $_.BusyRole -and -not $_.CleanupRequest -and $_.Status -ne 'NeedsSetup' -and $_.NextCheckAt -le $Now}|Sort-Object {[int]$_.Id})
    $replacements=@($eligible|Where-Object{Test-EmulatorPoolReplacementQueued $_})
    if($replacements.Count){return $replacements}
    return $eligible
}
function Assert-InstanceRestorationClosed {
    param($Settings,[int]$Id,$Journal)
    $inventory=Get-BootInventory $Settings;if(-not $inventory){throw 'Emulator inventory is unavailable; instance restoration will retry.'}
    $row=$inventory[$Id];if($row -and ($row.ProcessId -gt 0 -or $row.AndroidStarted -or $row.UiProcessId -gt 0 -or $row.VmProcessId -gt 0)){throw 'The affected emulator is still running.'}
    if(@(Get-InstanceRestorationHostProcesses $Settings $Id @($Journal.SourceHostProcesses) $inventory).Count){throw 'The affected emulator still has background processes.'}
}
function Get-AdbTransportFailure {
    param([string]$StandardOutput,[string]$StandardError)
    $diagnostic='^(?:adb(?:[.]exe)?:\s*(?:error:\s*)?|error:\s*)(?<detail>[^\r\n]+)$'
    foreach($line in @(($StandardError+"`n"+$StandardOutput) -split '\r?\n')){
        if($line.Trim() -notmatch $diagnostic){continue}
        $detail=$Matches.detail
        switch -Regex ($detail){
            '^device\s+(?:[''"][^''"\r\n]+[''"]\s+)?not found[.!]?$' {return 'Device missing'}
            '^device(?:\s+[''"][^''"\r\n]+[''"])?\s+offline[.!]?$' {return 'Device offline'}
            '^device(?:\s+[''"][^''"\r\n]+[''"])?\s+unauthorized(?:[.\s].*)?$' {return 'Device unauthorized'}
            '^no devices/emulators found[.!]?$' {return 'Device missing'}
            '^closed[.!]?$' {return 'Connection closed'}
            '^(?:cannot|failed to) connect to (?:127[.]0[.]0[.]1|localhost|\[::1\]|daemon|tcp:|[^\s:]+:\d+)(?:[:\s].*)?$' {return 'Connection failed'}
        }
    }
    return ''
}
function Read-PendingInstanceRestoration {
    param($Settings=$Config,[int]$Id=$InstanceIndex,[switch]$IncludeDeferred)
    $path=Get-InstanceRestorationPath $Settings $Id;if(-not [IO.File]::Exists($path)){return $null}
    $entry=ConvertFrom-Json ([IO.File]::ReadAllText($path))
    if($Id -le 0 -or $entry.Kind -cne 'InstanceRestoration' -or $entry.Id -ne $Id -or $entry.Version -ne 2 -or $entry.Token -notmatch '^[a-f0-9]{32}$' -or $entry.Phase -notin @('Queued','Closing','Preparing','Installing','Completed')){throw 'The instance-restoration journal is invalid.'}
    if($entry.Phase -eq 'Completed'){return $null}
    if($Settings.LauncherVpnOnly -and -not $IncludeDeferred){Assert-LauncherVpnOnlyInstanceRestorationSafe $Settings $Id $entry;return $null}
    return $entry
}
function Invoke-InstanceRestoration {
    param([switch]$FreshData)
    Assert-PoolSetupTurn;$id=[int]$InstanceIndex;if($id -le 0 -or $Config.ExcludedLdPlayerIds -contains $id -or -not (Test-LauncherServerGroupId $Config $id)){throw 'Instance restoration is outside the selected emulator IDs.'}
    Enter-EmulatorLoadingSlot;$path=Get-InstanceRestorationPath;$root=Join-Path $Config.LdPlayerInstallPath "vms/leidian$id";$vms=Join-Path $Config.LdPlayerInstallPath 'vms';Assert-LauncherManagedPath $root $vms;[IO.Directory]::CreateDirectory($root)|Out-Null
    $mutex=[Threading.Mutex]::new($false,($Config.RestoreMutexName+'-Restoration-'+$id));$held=$false;$journal=$null;$stage='';$locks=[Collections.Generic.List[object]]::new();$stageLocks=@{}
    try{
        while(-not $held){if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before instance restoration.')};try{$held=$mutex.WaitOne(500)}catch [Threading.AbandonedMutexException]{$held=$true}}
        Enter-EmulatorRestoreSlot;if($PoolWorkerControl){$PoolWorkerControl.ActiveRestoration=$true};$script:ReplacementFileTransaction=$true;if(-not (Read-PendingInstanceRestoration)){Write-LauncherInstanceRestorationRequest $Config $id ([string]$script:PendingRecoveryReason)};$journal=Read-PendingInstanceRestoration;if(-not $journal){Reset-InstanceRestorationRuntime;return}
        $cache=Get-LauncherIdentityCache $Config ([string]$journal.CacheToken) -Verify
        $journal|Add-Member NoteProperty CacheToken $cache.Token -Force;$journal.Phase='Closing';Write-TemplateStageManifest $path $journal;Set-EmulatorLiveObservation -EmulatorState InstanceRestoring -ResetApps
        Close-InstanceForRestoration -OldId $id -Settings $Config -Journal $journal -JournalPath $path;Assert-InstanceRestorationClosed $Config $id $journal
        if($journal.StagePath){Remove-LauncherSessionRecoveryStage $journal.StagePath $root}
        $backup=Get-LauncherPinnedNativeBackup $Config $id $journal;if(-not $backup){throw 'This instance has no complete saved backup.'};$native=Test-LauncherNativeBackup $backup
        if(-not $native){throw 'Create a native instance backup before using instance restoration.'}
        if($native -and -not $journal.BackupManifest){$journal|Add-Member NoteProperty BackupManifest $backup.Manifest -Force}
        foreach($file in @($cache.Manifest.Files)){$locks.Add([IO.File]::Open((Join-Path $cache.Directory $file.Name),'Open','Read','Read'))}
        $attempt=[guid]::NewGuid().ToString('N');$stage=Join-Path $root ('.session-recovery-'+$attempt);[IO.Directory]::CreateDirectory($stage)|Out-Null;Protect-DiskBackupDirectory $stage
        $journal|Add-Member NoteProperty AttemptToken $attempt -Force;$journal|Add-Member NoteProperty StagePath $stage -Force;$journal|Add-Member NoteProperty NativeRestoration $native -Force;$journal|Add-Member NoteProperty Step 'Preparing' -Force
        $targetConfig=Join-Path $vms "config/leidian$id.config";$targetVm=Join-Path $root 'leidian.vbox'
        if($native){
            $archiveLock=[IO.File]::Open($backup.ArchivePath,'Open','Read','Read');$locks.Add($archiveLock);$nativeWork=[IO.Path]::GetDirectoryName($path)
            $journal.Step='CheckingSourceArchive';Write-TemplateStageManifest $path $journal
            try{Test-LauncherNativeArchiveSessions $Config $backup $nativeWork}
            catch [System.Management.Automation.PipelineStoppedException]{throw}
            catch [OperationCanceledException]{throw}
            catch{throw (New-LauncherJournalRecoveryError ('Saved archive does not match its restoration record: '+$_.Exception.GetBaseException().Message+' Native restoration was not started. Original backup kept.'))}
            if(-not [IO.File]::Exists($targetConfig) -or -not [IO.File]::Exists($targetVm)){$bootstrap=New-LauncherCachedRestorationPlan $Config $id $cache '' '' $attempt;if(-not [IO.File]::Exists($targetConfig)){Write-ReplacementTextFile $targetConfig $bootstrap.ConfigText $vms};if(-not [IO.File]::Exists($targetVm)){Write-ReplacementTextFile $targetVm $bootstrap.VmText $vms}}
            $journal.Phase='Installing';$journal.Step='RestoringArchive';Write-TemplateStageManifest $path $journal
            Write-FlowStatus 'Restoring saved instance through LDPlayer...' -Key InstanceRestoration -Emulator
            $null=Invoke-LauncherNativeArchiveCommand $Config restore $id $backup.ArchivePath $nativeWork ([string]$Config.StopFilePath);Assert-InstanceRestorationClosed $Config $id $journal;[IO.Directory]::CreateDirectory($stage)|Out-Null;Protect-DiskBackupDirectory $stage
            foreach($name in @('data.vmdk','sdcard.vmdk','leidian.vbox','leidian.config')){$source=if($name -ceq 'leidian.config'){$targetConfig}else{Join-Path $root $name};if(-not [IO.File]::Exists($source)){throw ('Native restore did not create '+$name+'.')};[IO.File]::Move($source,(Join-Path $stage $name))}
        }
        $data=Join-Path $stage 'data.vmdk';$journal.Step='CheckingSavedSessions';Write-TemplateStageManifest $path $journal
        try{Test-LauncherNativeRestoredAccounts $Config $data $backup $stage}
        catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch [OperationCanceledException]{throw}
        catch{
            $nativeFailure=$_.Exception.GetBaseException().Message
            Write-FlowStatus ('Native-restored files differ from the verified archive. Retrying from the archive: '+$nativeFailure) -Key InstanceRestoration -Emulator
            $journal.Step='CopyingVerifiedArchive';Write-TemplateStageManifest $path $journal;Assert-InstanceRestorationClosed $Config $id $journal
            try{Restore-LauncherNativeStageFromArchive $Config $backup $stage;Test-LauncherNativeRestoredAccounts $Config $data $backup $stage}
            catch [System.Management.Automation.PipelineStoppedException]{throw}
            catch [OperationCanceledException]{throw}
            catch{throw (New-LauncherJournalRecoveryError ('Saved-session verification failed before journal recovery, including the archive-copy retry: '+$_.Exception.GetBaseException().Message+' Original backup and working files kept.'))}
            Assert-InstanceRestorationClosed $Config $id $journal
            Write-FlowStatus 'Archive-copy retry verified. Continuing restoration.' -Key InstanceRestoration -Emulator
        }
        $sessionBefore=Get-LauncherNativeSessionFingerprints $Config $data $stage
        $journal.Step='RecoveringFilesystem';Write-TemplateStageManifest $path $journal
        $journalRecovered=Repair-LauncherRestoredJournal $Config $data $stage ([string]$Config.StopFilePath)
        $validationBackup=$backup
        if($journalRecovered){
            try{$validationBackup=Get-LauncherRecoveredNativeProof $Config $data $backup $sessionBefore $stage}
            catch [System.Management.Automation.PipelineStoppedException]{throw}
            catch [OperationCanceledException]{throw}
            catch{throw (New-LauncherJournalRecoveryError ('Post-journal session verification failed: '+$_.Exception.GetBaseException().Message+' Original backup kept.'))}
        }
        $journal.Step='ApplyingCachedIdentity';Write-TemplateStageManifest $path $journal;Write-FlowStatus 'Applying cached LDPlayer 0 identifiers and SD card...' -Key InstanceRestoration -Emulator
        $plan=New-LauncherCachedRestorationPlan $Config $id $cache (Join-Path $stage 'leidian.vbox') (Join-Path $stage 'leidian.config') $attempt
        $plan.IdentityFiles=@(Set-LauncherCachedIdentity $Config $data $cache $stage ([string]$Config.StopFilePath))
        $sd=Join-Path $stage 'sdcard.vmdk';[IO.File]::Copy($cache.SdPath,$sd,$true);Flush-ReplacementFile $sd;$sdProof=@($cache.Manifest.Files|Where-Object Name -ceq 'sdcard.vmdk')[0];if(([IO.FileInfo]$sd).Length -ne $sdProof.Length -or (Get-FileHash -LiteralPath $sd).Hash -ine $sdProof.Sha256){throw 'The copied cached SD card did not verify.'}
        Set-TemplateDiskHostUuid $data $plan.DataUuid;Set-TemplateDiskHostUuid $sd $plan.SdUuid;Write-ReplacementTextFile (Join-Path $stage 'leidian.vbox') $plan.VmText $root;Write-ReplacementTextFile (Join-Path $stage 'leidian.config') $plan.ConfigText $root
        try{Test-LauncherNativeRestoredAccounts $Config $data $validationBackup $stage}
        catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch [OperationCanceledException]{throw}
        catch{throw (New-LauncherJournalRecoveryError ('Session verification failed after applying cached identifiers: '+$_.Exception.GetBaseException().Message+' Original backup kept.'))}
        Test-LauncherRecoveryIdentity $Config $id $plan $stage (Join-Path $stage 'leidian.config')
        foreach($name in @('data.vmdk','sdcard.vmdk')){$stageLocks[$name]=[IO.File]::Open((Join-Path $stage $name),'Open','Read','Read')}
        $journal.Phase='Installing';$journal.Step='InstallingFiles';Write-TemplateStageManifest $path $journal
        foreach($name in @('data.vmdk','sdcard.vmdk','leidian.vbox','leidian.config')){
            if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped during instance restoration. The next attempt will restore its backup again.')};Assert-InstanceRestorationClosed $Config $id $journal
            $source=Join-Path $stage $name;$destination=if($name -ceq 'leidian.config'){$targetConfig}else{Join-Path $root $name};if($stageLocks.ContainsKey($name)){$stageLocks[$name].Dispose();$stageLocks.Remove($name)}
            if([IO.File]::Exists($destination)){[IO.File]::Replace($source,$destination,[NullString]::Value)}else{[IO.File]::Move($source,$destination)}
            if($name -in @('data.vmdk','sdcard.vmdk')){$locks.Add([IO.File]::Open($destination,'Open','Read','Read'))}
        }
        Test-LauncherRecoveryIdentity $Config $id $plan $root $targetConfig;Assert-InstanceRestorationClosed $Config $id $journal
        Remove-LauncherSessionRecoveryStage $stage $root;$stage='';Clear-LauncherRestorationPiaRequest $Config $id;$journal.Phase='Completed';$journal.Step='Completed';$journal|Add-Member NoteProperty CompletedUtc ([datetime]::UtcNow.ToString('o')) -Force;Write-TemplateStageManifest $path $journal;Reset-InstanceRestorationRuntime
        Write-FlowStatus 'Instance restoration verified. Continuing normal startup.' -Key InstanceRestoration -Emulator
    }catch{
        $failure=$_
        if($journal){try{$journal.Phase='Queued';$journal|Add-Member NoteProperty LastError $failure.Exception.Message -Force;Write-TemplateStageManifest $path $journal}catch{}}
        $reason=$failure.Exception;while($reason -and -not $reason.Data['RestorationNeedsAttention']){$reason=$reason.InnerException}
        if($reason){
            if($PoolWorkerControl){$PoolWorkerControl.RestorationBlocked=$true;$PoolWorkerControl.RestorationBlockReason=$reason.Message}
            if($script:BootRequestRecord){Set-BootRequestPhase Failed}
            Write-FlowStatus $reason.Message -Key RestorationNeedsAttention -Emulator
            $pause=[OperationCanceledException]::new($reason.Message,$reason);$pause.Data['PoolNeedsSetup']=$true;$pause.Data['RestorationNeedsAttention']=$true;throw $pause
        }
        throw $failure
    }
    finally{if($PoolWorkerControl){$PoolWorkerControl.ActiveRestoration=$false};foreach($lock in $stageLocks.Values){$lock.Dispose()};foreach($lock in $locks){$lock.Dispose()};$script:ReplacementFileTransaction=$false;Exit-EmulatorRestoreSlot;if($held){$mutex.ReleaseMutex()};$mutex.Dispose()}
}




function Test-EmulatorPoolReplacementQueued {
    param($Record)
    return ($Record.StartupReplacementPriority -or ($Record.State -and ($Record.State.PendingInstanceRestoration -or $Record.State.PendingEmulatorRestore)))
}

function Clear-LauncherRecoveryQueues {
    $directory=(Get-LauncherConfigRoot $Config.ConfigFilePath);$root=Join-Path $directory 'restore';$keep=''
    Assert-LauncherManagedPath $root $directory
    $pending=Join-Path $directory 'launcher-import.pending.json'
    if($Config.ImportOfflineActive){
        $active=ConvertFrom-Json ([IO.File]::ReadAllText($pending))
        if($active.Token -notmatch '^[a-f0-9]{32}$'){throw 'The active import staging identity is invalid. Queue cleanup stopped.'}
        $keep=Join-Path $Config.RestoreStateDirectory ('import-'+$active.Token)
        Assert-LauncherManagedPath $keep $root
    }elseif([IO.File]::Exists($pending)){Remove-LauncherQueueItem $pending $directory}
    if([IO.Directory]::Exists($root)){
        foreach($item in @(Get-ChildItem -LiteralPath $root -Force)){Remove-LauncherQueueItem $item.FullName $root $keep}
    }
    $state=(Get-LauncherRecoveryPaths $Config).State
    if([IO.Directory]::Exists($state) -and -not ([IO.Path]::GetFullPath($state)).StartsWith([IO.Path]::GetFullPath($root).TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)){
        Assert-LauncherManagedPath $state $directory
        Remove-LauncherQueueItem $state $directory
    }
    $vms=Join-Path $Config.LdPlayerInstallPath 'vms'
    $configRoot=Join-Path $vms 'config'
    if([IO.Directory]::Exists($configRoot)){
        Assert-LauncherManagedPath $configRoot $vms
        foreach($file in @(Get-ChildItem -LiteralPath $configRoot -File -Force)){
            if($file.Name -match '^leidian\d+[.]config[.]cleanup-[a-f0-9]{32}[.]tmp(?:[.]write[.]tmp)?$'){Remove-LauncherQueueItem $file.FullName $vms}
        }
    }
    foreach($item in @(Get-ChildItem -LiteralPath $vms -Force)){
        if($item.PSIsContainer -and $item.Name -match '^leidian\d+$'){
            Assert-LauncherManagedPath $item.FullName $vms
            foreach($stage in @(Get-ChildItem -LiteralPath $item.FullName -Force -Directory)){
                if($stage.Name -match '^\.session-recovery-[a-f0-9]{32}$'){Remove-LauncherSessionRecoveryStage $stage.FullName $item.FullName}
            }
            foreach($file in @(Get-ChildItem -LiteralPath $item.FullName -Force -File)){
                if($file.Name -match '^(?:data|sdcard)[.]vmdk[.]recovery-[a-f0-9]{32}[.]tmp$|^(?:data|sdcard)[.]vmdk[.]copy[.]tmp$'){Remove-LauncherQueueItem $file.FullName $vms}
            }
        }elseif($item.Name -match '^[.](?:joiner|launcher)-(?:template|replacement|reset|cleanup)-\d+-[a-f0-9]{32}$|^[.]launcher-import-(?:reserved|created)-\d+[.]json$'){
            Remove-LauncherQueueItem $item.FullName $vms
        }
    }
    Write-Host 'All loading, recovery, replacement and pending-update queues were cleared.'
}
function Get-EmulatorPoolSetupCandidates {
    param($Records,$Scheduler,$LaunchGate,[datetime]$Now=[datetime]::UtcNow)
    $eligible=@($Records|Where-Object{-not $_.BusyRole -and -not $_.CleanupRequest -and -not $_.RestorationBlocked -and $_.Status -eq 'NeedsSetup' -and $_.NextCheckAt -le $Now})
    $occupied=@(@($Scheduler.Active.Keys)+@($Records|Where-Object{$_.BusyRole -eq 'Setup'}|ForEach-Object{[int]$_.Id})|ForEach-Object{[int]$_}|Sort-Object -Unique)
    $slotsFull=$Scheduler.ContainsKey('CurrentLimit') -and $null -ne $Scheduler.CurrentLimit -and $occupied.Count -ge [int]$Scheduler.CurrentLimit
    foreach($record in @($eligible|Sort-Object @{Expression={if(Test-EmulatorPoolReplacementQueued $_){0}else{1}}},@{Expression={[int]$_.Id}})){
        $reserved=$Scheduler.Active.ContainsKey([int]$record.Id)
        if($slotsFull -and -not $reserved){continue}
        $row=if($Scheduler.Inventory){$Scheduler.Inventory[[int]$record.Id]}else{$null}
        $running=$row -and ($row.ProcessId -gt 0 -or $row.AndroidStarted)
        if((Test-EmulatorPoolReplacementQueued $record) -or $reserved -or $running -or (-not $LaunchGate.Busy -and (-not $LaunchGate.Owner -or $record.LaunchOwner -ceq $LaunchGate.Owner))){$record}
    }
}
function Get-InstanceRestorationPath {
    param($Settings=$Config,[int]$Id=$InstanceIndex)
    return (Join-Path (Get-LauncherRecoveryPaths $Settings).State "instance-restoration-$Id.json")
}
function Sync-EmulatorPoolReplacementPriority {
    param($Records,$Scheduler)
    $Scheduler.ReplacementPriorityIds=@($Records|Where-Object{Test-EmulatorPoolReplacementQueued $_}|ForEach-Object{[int]$_.Id}|Sort-Object -Unique)
    $Scheduler.DispatchedSetupIds=@($Records|Where-Object{$_.BusyRole -eq 'Setup'}|ForEach-Object{[int]$_.Id}|Sort-Object -Unique)
}
function Initialize-EmulatorPoolReplacementPriority {
    param($Records,$Settings)
    $pending=@{}
    foreach($entry in @(Get-PendingInstanceRestorations $Settings)){$pending[[int]$entry.OldId]=$true}
    foreach($record in $Records){
        $id=[int]$record.Id
        if($pending.ContainsKey($id) -or (-not $Settings.LauncherVpnOnly -and (Read-PendingInstanceRestoration $Settings $id))){
            $record.StartupReplacementPriority=$true
        }
    }
    $ids=@($Records|Where-Object{$_.StartupReplacementPriority}|ForEach-Object{[int]$_.Id}|Sort-Object)
    if($ids.Count){Write-Host ('Queued instance restorations first: '+($ids -join ', ')+'. Other setup work follows in ascending ID order.')}
}
function Confirm-AdbTransportFailure {
    param([string]$FailureKind)
    Write-FlowStatus "ADB reported $($FailureKind.ToLowerInvariant()). Confirming with fresh connection probes..." -Key AdbConnection -Emulator
    for($attempt=1;$attempt -le 3;$attempt++){
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped during ADB connection confirmation.')}
        try{$probe=Invoke-NoRootNative @('adb','--index',"$InstanceIndex",'--command','shell echo LAUNCHER_ADB_READY') 3}
        catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch [OperationCanceledException]{throw}
        catch{
            $failure=[OperationCanceledException]::new('The ADB confirmation command could not run. Retrying setup without assuming a broken connection.')
            $failure.Data['PoolNeedsSetup']=$true;throw $failure
        }
        if($probe.Success -and $probe.Output -ceq 'LAUNCHER_ADB_READY'){
            Write-FlowStatus 'ADB ready. Retrying the check.' -Key AdbConnection -Emulator
            $failure=[OperationCanceledException]::new('ADB connection recovered. Retrying the interrupted check.')
            $failure.Data['PoolNeedsSetup']=$true;$failure.Data['AdbConnectionRecovered']=$true
            throw $failure
        }
        if($attempt -lt 3){Wait-FlowPause (Get-UniversalAdbInterval)}
    }
    Request-InstanceRestoration ("ADB connection failure confirmed by 3 fresh probes ($($FailureKind.ToLowerInvariant())).") -AdbConnection
}



function Test-EmulatorPoolNeedsLaunchReservation {
    param($Record,$Scheduler)
    if(Test-EmulatorPoolReplacementQueued $Record){return $false}
    if($Scheduler.Active.ContainsKey([int]$Record.Id)){return $false}
    $row=if($Scheduler.Inventory){$Scheduler.Inventory[[int]$Record.Id]}else{$null}
    return (-not $row -or ($row.ProcessId -le 0 -and -not $row.AndroidStarted))
}
function Initialize-LauncherLogUiNative {
    if('LauncherLogView' -as [type]){return}
    Add-Type -ReferencedAssemblies @('System.dll','System.Core.dll','System.Xml.dll','System.Drawing.dll','System.Windows.Forms.dll') -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;

public sealed class LauncherLogSelection {
    sealed class Entry {public string Text;public int Id;}
    readonly System.Collections.Generic.LinkedList<Entry> lines=new System.Collections.Generic.LinkedList<Entry>();
    readonly System.Collections.Generic.SortedSet<int> ids=new System.Collections.Generic.SortedSet<int>();
    readonly System.Text.StringBuilder pending=new System.Text.StringBuilder();
    readonly System.Text.RegularExpressions.Regex owner=new System.Text.RegularExpressions.Regex(@"^\s*(?:\[LDPlayer\s+(\d+)\]|LDPlayer\s+(\d+)(?=\s|:|$))",System.Text.RegularExpressions.RegexOptions.Compiled|System.Text.RegularExpressions.RegexOptions.IgnoreCase);
    int length;public int SelectedId=-1;public int Revision{get;private set;}
    const int Limit=1000000;
    int Id(string line){var match=owner.Match(line);int id;if(match.Success&&int.TryParse(match.Groups[1].Success?match.Groups[1].Value:match.Groups[2].Value,out id))return id;return -2;}
    public int[] Ids(){var values=new int[ids.Count];ids.CopyTo(values);return values;}
    public string Append(string text){
        var output=new System.Text.StringBuilder();if(string.IsNullOrEmpty(text))return "";pending.Append(text);
        string value=pending.ToString();int begin=0;
        for(int i=0;i<value.Length;i++)if(value[i]=='\n'){
            string line=value.Substring(begin,i+1-begin);begin=i+1;int id=Id(line);
            lines.AddLast(new Entry{Text=line,Id=id});length+=line.Length;if(id>=0&&ids.Add(id))Revision++;
            if(SelectedId==-1||SelectedId==id)output.Append(line);
        }
        pending.Clear();if(begin<value.Length)pending.Append(value.Substring(begin));
        if(pending.Length>Limit){string tail=pending.ToString(pending.Length-Limit,Limit);pending.Clear();pending.Append(tail);}
        while(length>Limit&&lines.Count>1){length-=lines.First.Value.Text.Length;lines.RemoveFirst();}
        return output.ToString();
    }
    public string Select(int id){SelectedId=id;var output=new System.Text.StringBuilder();foreach(var line in lines)if(id==-1||id==line.Id)output.Append(line.Text);return output.ToString();}
    public void Clear(){lines.Clear();ids.Clear();pending.Clear();length=0;SelectedId=-1;Revision++;}
}

public sealed class LauncherLiveLogFilter {
    readonly Dictionary<string,long> recent=new Dictionary<string,long>(StringComparer.Ordinal);
    readonly Dictionary<string,string> states=new Dictionary<string,string>(StringComparer.Ordinal);
    static readonly Regex instance=new Regex(@"^(\[LDPlayer \d+\](?:\[[^\]]+\])?)\s+(.*)$",RegexOptions.Compiled);
    static readonly Regex routine=new Regex(@"(?i)^(?:Waiting\b|New emulator starts are waiting\b)|\b(?:retrying|resuming saved|slot granted|checking|queued for|setup slot)\b|\b(?:data )?replacement \d+ -> \d+:",RegexOptions.Compiled);
    public string Filter(string text){
        if(String.IsNullOrEmpty(text))return text;
        var output=new StringBuilder();
        foreach(Match line in Regex.Matches(text,@"[^\r\n]+(?:\r?\n|$)|\r?\n")){
            string raw=line.Value,value=raw.TrimEnd('\r','\n');
            if(value.Equals("Starting tool...",StringComparison.Ordinal)){recent.Clear();states.Clear();}
            var match=instance.Match(value);string key=value;
            if(match.Success&&match.Groups[2].Value.StartsWith("Status:",StringComparison.Ordinal)){
                string prefix=match.Groups[1].Value,state=match.Groups[2].Value,previous;
                if(states.TryGetValue(prefix,out previous)&&previous==state)continue;
                if(states.Count>=2048)states.Clear();
                states[prefix]=state;
                foreach(string old in new List<string>(recent.Keys))if(old.StartsWith(prefix+" ",StringComparison.Ordinal))recent.Remove(old);
            }else{
                if(match.Success&&Regex.IsMatch(match.Groups[2].Value,@"(?i)\b(failed|paused|unavailable|unknown|disconnected|crashed|closed|recovery|replacement|not responding|timed out)\b")){
                    string prefix=match.Groups[1].Value;
                    foreach(string old in new List<string>(states.Keys))if(old==prefix||old.StartsWith(prefix+"[",StringComparison.Ordinal))states.Remove(old);
                }
                if(routine.IsMatch(value)){
                key=Regex.Replace(value,@"Waiting \d+ seconds for the next launch slot", "Waiting for the next launch slot");
                long now=Stopwatch.GetTimestamp(),last;
                if(recent.TryGetValue(key,out last)&&(now-last)/(double)Stopwatch.Frequency<60)continue;
                if(recent.Count>=2048)recent.Clear();
                recent[key]=now;
                }
            }
            output.Append(raw);
        }
        return output.ToString();
    }
}

public static class LauncherLogView {
    [StructLayout(LayoutKind.Sequential)]struct ScrollInfo {public uint cbSize,fMask;public int nMin,nMax;public uint nPage;public int nPos,nTrackPos;}
    [DllImport("user32.dll")]static extern bool GetScrollInfo(IntPtr window,int bar,ref ScrollInfo info);
    [DllImport("user32.dll",EntryPoint="SendMessageW")]static extern IntPtr PointMessage(IntPtr window,int message,IntPtr value,ref Point point);
    [DllImport("user32.dll",EntryPoint="SendMessageW")]static extern IntPtr SendMessage(IntPtr window,int message,IntPtr value,IntPtr data);
    public static bool AtBottom(RichTextBox box){
        if(!box.IsHandleCreated||box.TextLength==0)return true;
        var info=new ScrollInfo();info.cbSize=(uint)Marshal.SizeOf(typeof(ScrollInfo));info.fMask=0x17;
        if(!GetScrollInfo(box.Handle,1,ref info))return box.GetCharIndexFromPosition(new Point(1,Math.Max(0,box.ClientSize.Height-2)))>=box.TextLength-2;
        return info.nMax-info.nMin<=(int)info.nPage||info.nPos+(int)info.nPage>=info.nMax-1;
    }
    public static Point Position(RichTextBox box){var point=new Point();PointMessage(box.Handle,0x4DD,IntPtr.Zero,ref point);return point;}
    public static void SetPosition(RichTextBox box,Point point){PointMessage(box.Handle,0x4DE,IntPtr.Zero,ref point);}
    public static void Append(RichTextBox box,string text){
        if(box==null||box.IsDisposed||String.IsNullOrEmpty(text))return;
        bool bottom=AtBottom(box);Point scroll=Position(box);
        int selection=box.SelectionStart,length=box.SelectionLength;
        int anchor=box.GetCharIndexFromPosition(new Point(1,1));Point anchorScreen=box.GetPositionFromCharIndex(anchor);
        SendMessage(box.Handle,0xB,IntPtr.Zero,IntPtr.Zero);
        try{
            box.AppendText(text);int removed=0;
            if(box.TextLength>200000){
                string all=box.Text;removed=Math.Max(0,all.Length-100000);int line=all.IndexOf('\n',removed);
                if(line>=0&&line+1<all.Length)removed=line+1;
                box.Text=all.Substring(removed);
            }
            if(bottom){box.Select(box.TextLength,0);box.ScrollToCaret();}
            else{
                int start=Math.Max(0,selection-removed),end=Math.Max(0,selection+length-removed);
                box.Select(Math.Min(start,box.TextLength),Math.Min(Math.Max(0,end-start),Math.Max(0,box.TextLength-start)));
                if(removed>0){
                    int kept=Math.Max(0,anchor-removed);Point now=Position(box),location=box.GetPositionFromCharIndex(kept);
                    scroll=new Point(scroll.X,Math.Max(0,now.Y+location.Y-(anchor>=removed?anchorScreen.Y:0)));
                }
                SetPosition(box,scroll);
            }
        }finally{SendMessage(box.Handle,0xB,new IntPtr(1),IntPtr.Zero);box.Invalidate();}
    }
}

public sealed class LauncherOutputReader : IDisposable {
    readonly ConcurrentQueue<string> lines=new ConcurrentQueue<string>();readonly object gate=new object();readonly Process process;
    readonly StringBuilder stdoutXml=new StringBuilder(),stderrXml=new StringBuilder();StreamWriter writer;bool disposed;
    public LauncherOutputReader(Process process,string logFile){
        this.process=process;writer=new StreamWriter(new FileStream(logFile,FileMode.Append,FileAccess.Write,FileShare.ReadWrite),new UTF8Encoding(false));writer.AutoFlush=true;
        process.OutputDataReceived+=ReceiveOutput;process.ErrorDataReceived+=ReceiveError;
    }
    static string Decode(string value){return Regex.Replace(value,@"_x([0-9A-Fa-f]{4})_",m=>((char)Convert.ToInt32(m.Groups[1].Value,16)).ToString());}
    public static string ReadCliXml(string text){
        var result=new StringBuilder();var settings=new XmlReaderSettings();settings.DtdProcessing=DtdProcessing.Prohibit;settings.XmlResolver=null;settings.MaxCharactersInDocument=2097152;
        using(var reader=XmlReader.Create(new StringReader(text),settings)){
            var document=new XmlDocument();document.XmlResolver=null;document.Load(reader);
            foreach(XmlNode node in document.DocumentElement.ChildNodes){
                var element=node as XmlElement;if(element==null)continue;
                string stream=element.GetAttribute("S");
                if(!stream.Equals("error",StringComparison.OrdinalIgnoreCase)&&!stream.Equals("warning",StringComparison.OrdinalIgnoreCase))continue;
                var summary=element.SelectSingleNode("./*[local-name()='ToString']")??element.SelectSingleNode(".//*[local-name()='S' and @N='Message']");
                string message=Decode(summary==null?element.InnerText:summary.InnerText).TrimEnd('\r','\n');
                if(message.Length>0)result.AppendLine((stream.Equals("warning",StringComparison.OrdinalIgnoreCase)?"Warning: ":"")+message);
            }
        }
        return result.ToString();
    }
    void ReceiveOutput(object sender,DataReceivedEventArgs e){Receive(e.Data,stdoutXml);}
    void ReceiveError(object sender,DataReceivedEventArgs e){Receive(e.Data,stderrXml);}
    void Receive(string data,StringBuilder buffer){
        lock(gate){
            if(disposed)return;
            if(data==null){if(buffer.Length>0){buffer.Clear();lines.Enqueue("PowerShell output ended before it could be formatted. Full details are in worker.log."+Environment.NewLine);}return;}
            try{writer.WriteLine(data);}catch(IOException){}
            string trimmed=data.TrimStart();if(trimmed.StartsWith("#< CLIXML",StringComparison.Ordinal))return;
            if(buffer.Length==0&&!trimmed.StartsWith("<Objs",StringComparison.Ordinal)){lines.Enqueue(data+Environment.NewLine);return;}
            buffer.AppendLine(data);
            if(buffer.Length>2097152){buffer.Clear();lines.Enqueue("PowerShell output was too large to format. Full details are in worker.log."+Environment.NewLine);return;}
            if(data.IndexOf("</Objs>",StringComparison.Ordinal)<0)return;
            try{string decoded=ReadCliXml(buffer.ToString());if(decoded.Length>0)lines.Enqueue(decoded);}
            catch(XmlException){lines.Enqueue("PowerShell output could not be formatted. Full details are in worker.log."+Environment.NewLine);}
            finally{buffer.Clear();}
        }
    }
    public void Start(){process.BeginOutputReadLine();process.BeginErrorReadLine();}
    public string Drain(){var text=new StringBuilder();string line;while(text.Length<262144&&lines.TryDequeue(out line))text.Append(line);return text.ToString();}
    public void Dispose(){lock(gate){if(disposed)return;disposed=true;process.OutputDataReceived-=ReceiveOutput;process.ErrorDataReceived-=ReceiveError;writer.Dispose();}}
}

'@
}
function Format-LauncherLogReason {
    param([string]$Message)
    $message=$Message.TrimEnd([char[]]' .')
    if($message -match '^LDPlayer command exceeded (\d+) seconds:\s*(.+)$'){
        $seconds=$Matches[1];$command=$Matches[2]
        $action=switch -Regex ($command){
            'dumpsys.*window' {'App-window check';break}
            'pm list|pm path' {'Package check';break}
            'getprop|LAUNCHER_ADB_READY' {'ADB check';break}
            '^list2' {'Emulator list check';break}
            'screencap' {'Screen capture';break}
            'runapp|am start' {'App opening';break}
            'killapp|force-stop' {'App closing';break}
            default {'LDPlayer command'}
        }
        return "$action timed out after ${seconds}s"
    }
    return $message
}
function Register-GameAttemptFailure {
    param([string]$Reason='Game attempt timed out.')
    $key=Get-AppAttemptFailureKey
    if(-not $key){return}
    Register-AppAttemptFailure -Reason $Reason -AttemptKey $key
    if($script:AppAttemptReplacementPending){
        $limit=3;if($Config.AppAttemptFailureLimit){$limit=[int]$Config.AppAttemptFailureLimit}
        Request-InstanceRestoration "App/game attempt limit reached ($($script:AppAttemptFailureCounts[$Config.GamePackage])/$limit): $Reason"
    }
}
function Get-HybridWindowSnapshot {
    param([datetime]$Deadline=[datetime]::UtcNow.AddSeconds($Config.CommandTimeout),[switch]$Fresh)
    $ttl=[math]::Max(1,[math]::Min(3,$Config.PollInterval))
    if(-not $Fresh -and $script:AppWindowSnapshotInstance -eq $InstanceIndex -and $script:AppWindowSnapshotTicks -gt 0){
        $age=([Diagnostics.Stopwatch]::GetTimestamp()-$script:AppWindowSnapshotTicks)/[double][Diagnostics.Stopwatch]::Frequency
        if($age -lt $ttl -and $script:AppWindowSnapshot -match 'LAUNCHER_PID:'){return $script:AppWindowSnapshot}
    }
    $command='shell for p in '+($Config.GamePackages -join ' ')+'; do echo LAUNCHER_PID:$p:$(pidof $p); done; dumpsys -t 5 window windows'
    $remaining=[math]::Ceiling(($Deadline-[datetime]::UtcNow).TotalSeconds)
    if($remaining -le 0){throw (New-GameStatusReadError 'The app-window check reached its deadline.')}
    $windows=Invoke-Android $command -TimeoutSeconds ([math]::Min(6,$remaining))
    $windows=$windows -replace '\r+\n',"`n"
    if($windows -notmatch 'WINDOW MANAGER WINDOWS|mCurrentFocus=' -or $windows -match 'DUMP TIMEOUT'){throw (New-GameStatusReadError 'Android app-window state is unavailable.')}
    $script:AppWindowSnapshot=$windows;$script:AppWindowSnapshotInstance=$InstanceIndex;$script:AppWindowSnapshotTicks=[Diagnostics.Stopwatch]::GetTimestamp()
    return $windows
}
function Get-LauncherEarlyDisconnectTime {return [datetime]::UtcNow}
function Assert-LauncherEndpointProxy {
    param([string]$Value)
    if([string]::IsNullOrWhiteSpace($Value)){return}
    Initialize-HybridStatusNative
    try{$null=[LauncherPcPresence]::CreateProxy($Value)}catch{throw 'RobloxEndpointProxy must be blank or login:password@hostname:port.'}
}
function Get-HybridSavedAccounts {
    $root=Get-DiskBackupRoot $Config;$selection=(@($Config.LdPlayerIds|Sort-Object -Unique) -join ',')+'|'+($Config.GamePackages -join ',')
    if($script:HybridAccounts -and $script:HybridAccountsSelection -ceq $selection -and $script:HybridAccountsCheckedUtc -and ([datetime]::UtcNow-$script:HybridAccountsCheckedUtc).TotalSeconds -lt 60){return $script:HybridAccounts}
    $accounts=@{}
    foreach($id in $Config.LdPlayerIds){$entry=Get-DiskBackupEntry $Config ([int]$id);if(-not $entry){continue};foreach($package in $Config.GamePackages){$user=0L;if([long]::TryParse([string]$entry.Manifest.Apps.$package.Profile.userId,[ref]$user) -and $user -gt 0){$accounts["$id|$package"]=$user}}}
    $script:HybridAccounts=$accounts;$script:HybridAccountsSelection=$selection;$script:HybridAccountsCheckedUtc=[datetime]::UtcNow;return $accounts
}
function Get-HybridAppState {
    param($Instance)
    if($script:HybridBoot -ne $Instance.ProcessId -or -not $script:HybridApps -or $script:HybridForceJoinAfterRecovery){
        $script:HybridBoot=$Instance.ProcessId;$script:HybridApps=@{};$script:HybridPresenceSamples=@{}
        foreach($package in $Config.GamePackages){$script:HybridApps[$package]=@{Ready=$false;AttemptId=$null;LinkSentUtc=$null;JoiningUtc=$null;LastState='';LastNegativeTicks=0L;NegativeCount=0;Opened=$false;OpenedUtc=$null;OpenRequestUtc=$null;RecoveryCheckUtc=$null;RecoveryPending=$false;RecoveryCloseCompleted=$false;CleanupCloseCompleted=$false;RecoveryReason='';NeedsFreshJoin=[bool]$script:HybridForceJoinAfterRecovery}}
        $script:HybridForceJoinAfterRecovery=$false
    }
    return $script:HybridApps
}
function Start-HybridServerLinkAttempt {
    param([int]$Attempt)
    if(-not $script:HybridApps -or -not $script:HybridApps.ContainsKey($Config.GamePackage)){return}
    $app=$script:HybridApps[$Config.GamePackage]
    if($Attempt -gt 1 -or -not $app.AttemptId){$app.AttemptId=[guid]::NewGuid().ToString('N')}
    $app.Ready=$false;$app.LinkSentUtc=[datetime]::UtcNow;$app.JoiningUtc=$null
}
function Initialize-HybridStatusNative {
    if('LauncherPcPresence' -as [type]){return}
    $gate=[string]::Intern('Launcher.HybridStatus');[Threading.Monitor]::Enter($gate)
    try{if(-not ('LauncherPcPresence' -as [type])){Add-Type -ReferencedAssemblies @('System.dll','System.Core.dll','System.Web.Extensions.dll','System.Drawing.dll') -TypeDefinition @'
using System;
using System.IO;
using System.Net;
using System.Text;
using System.Collections.Generic;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Drawing;

public sealed class LauncherPresenceResult {
    public bool Available;
    public int Type=-1;
    public long SampleTicks;
    public long FirstSampleTicks;
    public string Error="";
}
public sealed class LauncherEndpointStatus {
    public string State="Waiting",Error="",RateLimit="",RateRemaining="";
    public bool InFlight;
    public int HttpStatus,RequestedCount,ReturnedCount;
    public long RequestCount,LastAttemptTicks,LastSuccessTicks,LastCompletedTicks,NextRequestTicks,FreshUntilTicks;
}
public static class LauncherPcPresence {
    static readonly object gate=new object();
    static readonly Dictionary<long,LauncherPresenceResult> results=new Dictionary<long,LauncherPresenceResult>();
    static readonly HashSet<long> requested=new HashSet<long>();
    static readonly Dictionary<long,LauncherPresenceResult> firstSamples=new Dictionary<long,LauncherPresenceResult>();
    static bool busy;
    static DateTime next=DateTime.MinValue;
    static string failure="Waiting for a Roblox endpoint response.";
    static string endpointState="Waiting",endpointError="",rateLimit="",rateRemaining="";
    static int httpStatus,requestedCount,returnedCount;
    static long requestCount,lastAttemptTicks,lastSuccessTicks,lastCompletedTicks,freshUntilTicks;
    public static WebProxy CreateProxy(string value){
        if(String.IsNullOrWhiteSpace(value))return null;
        const string message="RobloxEndpointProxy must be blank or login:password@hostname:port.";
        try{
            value=value.Trim();int at=value.LastIndexOf('@');
            if(at<=0||at==value.Length-1)throw new FormatException();
            string auth=value.Substring(0,at),address=value.Substring(at+1);int colon=auth.IndexOf(':');
            if(colon<=0||colon==auth.Length-1||address.IndexOfAny(new[]{'/', '?', '#', '@', '\\'})>=0)throw new FormatException();
            int portAt=address.LastIndexOf(':');int port;
            if(portAt<=0||!Int32.TryParse(address.Substring(portAt+1),out port)||port<1||port>65535)throw new FormatException();
            Uri uri;
            if(!Uri.TryCreate("http://"+address,UriKind.Absolute,out uri)||uri.Port!=port||String.IsNullOrEmpty(uri.Host)||!String.IsNullOrEmpty(uri.UserInfo)||uri.AbsolutePath!="/")throw new FormatException();
            string user=Uri.UnescapeDataString(auth.Substring(0,colon)),password=Uri.UnescapeDataString(auth.Substring(colon+1));
            if(user.IndexOfAny(new[]{'\r','\n','\0'})>=0||password.IndexOfAny(new[]{'\r','\n','\0'})>=0)throw new FormatException();
            return new WebProxy(uri,false){UseDefaultCredentials=false,Credentials=new NetworkCredential(user,password)};
        }catch{throw new FormatException(message);}
    }
    public static HttpWebRequest CreateRequest(string proxy){
        var request=(HttpWebRequest)WebRequest.Create("https://presence.roblox.com/v1/presence/users");
        request.Proxy=CreateProxy(proxy);
        return request;
    }
    public static LauncherEndpointStatus Snapshot(){
        lock(gate){return new LauncherEndpointStatus{State=endpointState,Error=endpointError,RateLimit=rateLimit,RateRemaining=rateRemaining,InFlight=busy,HttpStatus=httpStatus,RequestedCount=requestedCount,ReturnedCount=returnedCount,RequestCount=requestCount,LastAttemptTicks=lastAttemptTicks,LastSuccessTicks=lastSuccessTicks,LastCompletedTicks=lastCompletedTicks,NextRequestTicks=next.Ticks,FreshUntilTicks=freshUntilTicks};}
    }
    public static bool CanMonitor(){
        lock(gate){return !busy&&endpointState=="Success"&&httpStatus==200&&requestedCount>0&&returnedCount==requestedCount&&DateTime.UtcNow.Ticks<=freshUntilTicks;}
    }
    public static Dictionary<long,LauncherPresenceResult> CachedBatch(){
        lock(gate){
            var copy=new Dictionary<long,LauncherPresenceResult>();
            if(!CanMonitor())return copy;
            foreach(long id in requested){LauncherPresenceResult value;if(results.TryGetValue(id,out value)&&value.Available)copy[id]=new LauncherPresenceResult{Available=true,Type=value.Type,SampleTicks=value.SampleTicks,FirstSampleTicks=value.FirstSampleTicks};}
            return copy;
        }
    }
    public static bool IsCurrentSample(long id,long ticks,int type){
        lock(gate){LauncherPresenceResult value;return CanMonitor()&&results.TryGetValue(id,out value)&&value.Available&&value.SampleTicks==ticks&&value.Type==type;}
    }
    public static LauncherPresenceResult Get(long id,long[] ids,int interval,string stop){
        return Get(id,ids,interval,stop,"");
    }
    public static LauncherPresenceResult Get(long id,long[] ids,int interval,string stop,string proxy){
        lock(gate){
            var wanted=new HashSet<long>();foreach(long user in ids)if(user>0)wanted.Add(user);if(id>0)wanted.Add(id);
            if(!busy&&!requested.SetEquals(wanted)){requested.Clear();requested.UnionWith(wanted);firstSamples.Clear();results.Clear();next=DateTime.MinValue;freshUntilTicks=0;endpointState="Waiting";}
            DateTime now=DateTime.UtcNow;
            if(!busy&&now>=next&&!File.Exists(stop)){
                busy=true;var batch=new List<long>(requested);batch.Sort();
                Task.Run(delegate{Fetch(batch,Math.Max(1,interval),stop,proxy);});
            }
            LauncherPresenceResult value;
            int batchDelay=Math.Max(interval,((requested.Count+49)/50)*2);
            if(results.TryGetValue(id,out value)&&value.Available&&(value.Type!=0||CanMonitor())&&now.Ticks-value.SampleTicks<=TimeSpan.FromSeconds(Math.Max(10,batchDelay*2)).Ticks){
                return new LauncherPresenceResult{Available=true,Type=value.Type,SampleTicks=value.SampleTicks,FirstSampleTicks=value.FirstSampleTicks};
            }
            return new LauncherPresenceResult{Available=false,Error=results.TryGetValue(id,out value)&&!value.Available?"Waiting for the next Roblox endpoint check to confirm offline status.":failure};
        }
    }
    static void Fetch(List<long> ids,int interval,string stop,string proxy){
        int delay=Math.Max(interval,((ids.Count+49)/50)*2);string error="";
        int received=0;bool cancelled=false;var fetched=new Dictionary<long,LauncherPresenceResult>();
        lock(gate){requestedCount=requested.Count;returnedCount=0;}
        try{
            for(int start=0;start<ids.Count;start+=50){
                if(File.Exists(stop)){cancelled=true;return;}
                var batch=ids.GetRange(start,Math.Min(50,ids.Count-start));
                string body="{\"userIds\":["+String.Join(",",batch.ToArray())+"]}";
                var request=CreateRequest(proxy);
                request.Method="POST";request.ContentType="application/json";request.Accept="application/json";
                request.UserAgent="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/158.0.0.0 Safari/537.36";
                request.Referer="https://www.roblox.com/";request.KeepAlive=true;request.Timeout=10000;request.ReadWriteTimeout=10000;
                request.AutomaticDecompression=DecompressionMethods.GZip|DecompressionMethods.Deflate;
                request.Headers["Accept-Language"]="en-US,en;q=0.9";request.Headers["Origin"]="https://www.roblox.com";
                request.Headers["Sec-Fetch-Dest"]="empty";request.Headers["Sec-Fetch-Mode"]="cors";request.Headers["Sec-Fetch-Site"]="same-site";
                request.Headers["Cache-Control"]="no-cache";request.Headers["Pragma"]="no-cache";
                request.AllowAutoRedirect=false;request.CookieContainer=null;
                ServicePointManager.SecurityProtocol|=SecurityProtocolType.Tls12;
                byte[] data=Encoding.UTF8.GetBytes(body);request.ContentLength=data.Length;
                lock(gate){requestCount++;lastAttemptTicks=DateTime.UtcNow.Ticks;httpStatus=0;}
                try{
                    using(Stream stream=request.GetRequestStream()){stream.Write(data,0,data.Length);}
                    IAsyncResult pending=request.BeginGetResponse(null,null);
                    using(WaitHandle wait=pending.AsyncWaitHandle){
                        var timer=Stopwatch.StartNew();
                        while(!wait.WaitOne(100)){
                            if(File.Exists(stop)||timer.ElapsedMilliseconds>=10000){request.Abort();throw new IOException("Roblox endpoint request stopped or timed out.");}
                        }
                    }
                    using(var response=(HttpWebResponse)request.EndGetResponse(pending)){
                        lock(gate){httpStatus=(int)response.StatusCode;rateLimit=response.Headers["x-ratelimit-limit"]??"";rateRemaining=response.Headers["x-ratelimit-remaining"]??"";}
                        if((int)response.StatusCode!=200)throw new IOException("Roblox endpoint response was not successful.");
                        string json;
                        using(var reader=new StreamReader(response.GetResponseStream(),Encoding.UTF8)){
                            char[] buffer=new char[4096];var text=new StringBuilder();int n;
                            while((n=reader.Read(buffer,0,buffer.Length))>0){text.Append(buffer,0,n);if(text.Length>1048576)throw new IOException("Roblox endpoint response exceeded its limit.");}
                            json=text.ToString();
                        }
                        var serializer=new JavaScriptSerializer();serializer.MaxJsonLength=1048576;
                        var root=serializer.DeserializeObject(json) as Dictionary<string,object>;object entries;
                        if(root==null||!root.TryGetValue("userPresences",out entries))throw new IOException("Roblox endpoint response was incomplete.");
                        var rows=entries as object[];if(rows==null)throw new IOException("Roblox endpoint response was incomplete.");
                        long ticks=DateTime.UtcNow.Ticks;
                        var seen=new HashSet<long>();
                        lock(gate){
                            foreach(object item in rows){
                                var row=item as Dictionary<string,object>;object user,kind;
                                if(row==null||!row.TryGetValue("userId",out user)||!row.TryGetValue("userPresenceType",out kind))continue;
                                long number=Convert.ToInt64(user);int type=Convert.ToInt32(kind);
                                if(batch.Contains(number)&&type>=0&&type<=3){fetched[number]=new LauncherPresenceResult{Available=true,Type=type,SampleTicks=ticks};seen.Add(number);}
                            }
                            received+=seen.Count;returnedCount=received;
                        }
                    }
                }catch(WebException ex){
                    var response=ex.Response as HttpWebResponse;
                    if(response!=null){using(response){
                        int status=(int)response.StatusCode;
                        lock(gate){httpStatus=status;rateLimit=response.Headers["x-ratelimit-limit"]??"";rateRemaining=response.Headers["x-ratelimit-remaining"]??"";}
                        error="Roblox endpoint HTTP "+status+". Will retry.";
                    }}else error="Roblox endpoint connection failed. Will retry.";
                    throw new IOException(error);
                }finally{request.Abort();}
            }
        }catch(Exception){if(error.Length==0)error="Roblox endpoint is unavailable. Will retry.";}
        finally{
            lock(gate){
                if(!cancelled&&error.Length==0&&received!=ids.Count)error="Some account statuses were missing from the response.";
                if(error.Length>0){results.Clear();firstSamples.Clear();freshUntilTicks=0;delay=1;failure=error;}
                else{failure="Waiting for a Roblox endpoint response.";}
                lastCompletedTicks=DateTime.UtcNow.Ticks;
                if(cancelled){results.Clear();firstSamples.Clear();freshUntilTicks=0;endpointState="Stopped";endpointError="";}
                else if(error.Length>0){endpointState="Error";endpointError=error;}
                else if(ids.Count>0&&received==ids.Count){
                    results.Clear();
                    foreach(var item in fetched){
                        LauncherPresenceResult previous;
                        if(item.Value.Type==0){
                            if(firstSamples.TryGetValue(item.Key,out previous)){item.Value.FirstSampleTicks=previous.SampleTicks;}
                            else{firstSamples[item.Key]=item.Value;item.Value.Available=false;}
                        }else{firstSamples.Remove(item.Key);}
                        results[item.Key]=item.Value;
                    }
                    endpointState="Success";endpointError="";lastSuccessTicks=lastCompletedTicks;returnedCount=requested.Count;
                    freshUntilTicks=DateTime.UtcNow.AddSeconds(Math.Max(10,delay*2)).Ticks;
                }
                else{endpointState="Incomplete";endpointError="Some account statuses were missing from the response.";}
                next=DateTime.UtcNow.AddSeconds(delay);busy=false;
            }
        }
    }
}

public static class LauncherMarkerPixels {
    static bool ColorAt(Bitmap bitmap,int x,int y,int r,int g,int b,double scale){
        if(x<0||y<0||x>=bitmap.Width||y>=bitmap.Height)return false;
        Color c=bitmap.GetPixel(x,y);return Math.Abs(c.R-r*scale)<=12&&Math.Abs(c.G-g*scale)<=12&&Math.Abs(c.B-b*scale)<=12;
    }
    public static int Inspect(byte[] png,int left,int top,int width,int height){
        if(png.Length<24||png.Length>33554432||png[0]!=137||png[1]!=80||png[2]!=78||png[3]!=71)throw new IOException("Invalid screen capture.");
        long w=((long)png[16]<<24)|((long)png[17]<<16)|((long)png[18]<<8)|png[19];
        long h=((long)png[20]<<24)|((long)png[21]<<16)|((long)png[22]<<8)|png[23];
        if(w<=0||h<=0||w*h>16777216)throw new IOException("Screen capture exceeds its size limit.");
        using(var stream=new MemoryStream(png,false))using(var bitmap=new Bitmap(stream)){
            int x0=Math.Max(0,left),y0=Math.Max(0,top),x1=Math.Min(bitmap.Width,left+width),y1=Math.Min(bitmap.Height,top+height);
            if(width<=0||height<=0){x0=0;y0=0;x1=bitmap.Width;y1=bitmap.Height;}
            int scanRight=x0+Math.Max(16,(x1-x0)/5),scanTop=y1-Math.Max(24,(y1-y0)/3);
            for(int y=Math.Max(y0,scanTop);y<y1;y++)for(int x=x0;x<Math.Min(x1,scanRight);x++){
                Color origin=bitmap.GetPixel(x,y);
                double scale=(origin.R/235.0+origin.B/215.0)/2;
                if(scale<0.5||scale>1.08||!ColorAt(bitmap,x,y,235,19,215,scale))continue;
                for(int d=3;d<=15;d++){
                    if(x+d>=x1||y+d>=y1)continue;
                    if(x+d+1>=x1)continue;
                    if(!ColorAt(bitmap,x+d,y,19,231,215,scale)||!ColorAt(bitmap,x,y+d,245,221,35,scale))continue;
                    if(!ColorAt(bitmap,x+1,y,235,19,215,scale)||!ColorAt(bitmap,x+d+1,y,19,231,215,scale)||!ColorAt(bitmap,x+1,y+d,245,221,35,scale))continue;
                    if(ColorAt(bitmap,x+d,y+d,41,231,83,scale)&&ColorAt(bitmap,x+d+1,y+d,41,231,83,scale))return 0;
                    if(ColorAt(bitmap,x+d,y+d,41,83,231,scale)&&ColorAt(bitmap,x+d+1,y+d,41,83,231,scale))return 1;
                }
            }return -1;
        }
    }
    public static byte[] Capture(string adb,int id,int seconds,string stop){
        var info=new ProcessStartInfo(adb,"-s emulator-"+(5554+id*2)+" exec-out screencap -p");
        info.UseShellExecute=false;info.CreateNoWindow=true;info.RedirectStandardOutput=true;info.RedirectStandardError=true;
        using(var process=new Process()){
            process.StartInfo=info;process.Start();
            var output=Task.Run(delegate{
                using(var memory=new MemoryStream()){
                    byte[] buffer=new byte[16384];int n;
                    while((n=process.StandardOutput.BaseStream.Read(buffer,0,buffer.Length))>0){memory.Write(buffer,0,n);if(memory.Length>33554432)throw new IOException("Screen capture exceeded its limit.");}
                    return memory.ToArray();
                }
            });
            var error=process.StandardError.ReadToEndAsync();var watch=Stopwatch.StartNew();
            try{
                while(!process.WaitForExit(100)){if(File.Exists(stop)||watch.Elapsed.TotalSeconds>=seconds)throw new IOException("Screen capture stopped or timed out.");}
                if(!Task.WaitAll(new Task[]{output,error},1000)||process.ExitCode!=0||error.Result.Trim().Length>0)throw new IOException("Screen capture is unavailable.");
                return output.Result;
            }finally{if(!process.HasExited)process.Kill();}
        }
    }
}

'@}}
    finally{[Threading.Monitor]::Exit($gate)}
}
function Assert-HybridRecoveryPrecedence {
    if($script:PendingInstanceRestoration -or $script:PendingEmulatorRestore){
        $failure=[OperationCanceledException]::new('Pending recovery must finish before checking Roblox endpoint status.')
        $failure.Data['PoolNeedsSetup']=$true;throw $failure
    }
    if($script:CurrentEmulatorInstance){Sync-AppCrashBoot -BootIdentity ([long]$script:CurrentEmulatorInstance.ProcessId)}
    Assert-LauncherEarlyDisconnectRestoration
    if($script:AppAttemptReplacementPending){
        $Config=$Config.Clone();$Config.GamePackage=[string]$script:AppAttemptReplacementPending
        Request-InstanceRestoration 'The app/game attempt limit was already reached. Completing instance restoration before checking Roblox endpoint status.'
    }
    if($script:AppCrashRestartPending){
        $Config=$Config.Clone();$Config.GamePackage=[string]$script:AppCrashRestartPending
        Request-InstanceRestoration 'The Android crash limit was already reached. Completing recovery before checking Roblox endpoint status.'
    }
}
function Confirm-HybridUnavailableAppState {
    param([string]$State,[string]$Package,$App,[string]$Detail='')
    $App.Ready=$false
    $timeout=30;if($Config.AppStateRecoveryTimeout){$timeout=[int]$Config.AppStateRecoveryTimeout}
    $sample=if($script:HybridPresenceSamples){$script:HybridPresenceSamples[$Package]}else{$null}
    $reason=if($Detail){' '+$Detail}elseif($State -eq 'Unknown' -and $sample -and -not $sample.Available){' '+$sample.Error}else{''}
    $label=if($State -eq 'Minimized'){'Hidden'}else{$State}
    if($script:PoolRole -eq 'Monitor'){
        if(-not $App.AttemptId){$App.AttemptId=[guid]::NewGuid().ToString('N')}
        $App.RecoveryCheckUtc=$null
        Write-FlowStatus ("$label. Queued for a setup check (${timeout}s)."+$reason) -Key Status
        Request-LauncherMonitorCleanup -Package $Package -AlreadyClosed:($State -eq 'Closed') -Reason (Get-LauncherCleanupAppReason $Package $State)
        Assert-PoolSetupTurn
    }
    if($State -eq 'Unknown' -or -not $App.OpenRequestUtc){
        if(-not $App.RecoveryCheckUtc){
            $App.RecoveryCheckUtc=[datetime]::UtcNow
            Write-FlowStatus ("$label. Checking again for ${timeout}s before recovery."+$reason) -Key Status
        }
        $elapsed=([datetime]::UtcNow-$App.RecoveryCheckUtc).TotalSeconds
        if($elapsed -lt $timeout){
            Wait-FlowPause ([int][math]::Min([math]::Max(1,$Config.PollInterval),[math]::Max(1,[math]::Ceiling($timeout-$elapsed))))
            return 'Waiting'
        }
        if($State -ne 'Closed' -and -not $App.AttemptId){$App.AttemptId=[guid]::NewGuid().ToString('N')}
        Reset-HybridAppForRecovery $Package $App "No usable app state for ${timeout}s."
        return 'Recovered'
    }
    return 'Opening'
}
function Assert-LauncherEarlyDisconnectRestoration {
    if(-not $script:EarlyDisconnectRestorationPending){return}
    $pending=$script:EarlyDisconnectRestorationPending
    $Config=$Config.Clone();$Config.GamePackage=[string]$pending.Package
    Request-InstanceRestoration ([string]$pending.Reason)
}
function Get-HybridMarkerPhase {
    param([int[]]$Bounds)
    Initialize-HybridStatusNative
    $adb=Join-Path $Config.LdPlayerInstallPath 'adb.exe'
    $key="$InstanceIndex|$($script:CurrentEmulatorInstance.ProcessId)"
    if($script:HybridCapture -and $script:HybridCapture.Key -ceq $key -and ([datetime]::UtcNow-$script:HybridCapture.At).TotalSeconds -lt 1){$capture=$script:HybridCapture.Bytes}
    else{
        $adbLease=Enter-LauncherAdbInterval @('adb','--index',"$InstanceIndex",'--command','exec-out screencap -p')
        try{$capture=[LauncherMarkerPixels]::Capture($adb,$InstanceIndex,[math]::Min(8,$Config.CommandTimeout),[string]$Config.StopFilePath)}
        finally{if($adbLease){$adbLease.Dispose()}}
        $script:HybridCapture=@{Key=$key;At=[datetime]::UtcNow;Bytes=$capture}
    }
    return [LauncherMarkerPixels]::Inspect($capture,$Bounds[0],$Bounds[1],$Bounds[2],$Bounds[3])
}
function Reset-HybridAppRecoveryTimers {
    if($script:HybridApps){foreach($app in $script:HybridApps.Values){if($app.LastState -notin @('Unknown','Minimized','Closed')){$app.RecoveryCheckUtc=$null}}}
}
function Open-HybridAppOnFirstSetup {
    param([string]$Package,$App)
    if($script:PoolRole -ne 'Setup' -or $App.InitialOpenChecked -or $App.Ready -or $App.Opened -or $App.OpenedUtc -or $App.OpenRequestUtc -or $App.AttemptId -or $App.LinkSentUtc -or $App.JoiningUtc -or $App.RecoveryPending -or $App.RecoveryCheckUtc){return}
    $reply=Invoke-Android ('shell pidof '+$Package+'; echo LAUNCHER_APP_PROCESS_DONE:$?')
    if($reply -notmatch '(?m)^LAUNCHER_APP_PROCESS_DONE:([01])\s*$'){throw (New-GameStatusReadError 'Initial game-app process check is unavailable.')}
    $status=[int]$Matches[1];$body=[regex]::Replace($reply,'(?m)^LAUNCHER_APP_PROCESS_DONE:[01]\s*$','').Trim()
    if($status -eq 0 -and $body -match '^\d+(?:\s+\d+)*$'){$App.InitialOpenChecked=$true;return}
    if($status -ne 1 -or $body){throw (New-GameStatusReadError 'Initial game-app process check is incomplete.')}
    if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before opening the game app.')}
    $App.InitialOpenChecked=$true
    Write-FlowStatus 'Opening game app...' -Key AppOpen
    Open-HybridAppForSetup $Package $App
}
function Update-LauncherEndpointUi {
    param($Endpoint,[bool]$Running,[switch]$Resetting,[switch]$Unavailable)
    if(-not $Ui -or -not $Ui.EndpointStatus){return}
    if($Endpoint){$Ui.LastEndpointStatus=$Endpoint}
    elseif(-not $Running -or $Resetting -or $Unavailable){$Endpoint=$Ui.LastEndpointStatus}
    $model=Get-LauncherEndpointUiModel -Endpoint $Endpoint -Running $Running -Resetting:$Resetting -Unavailable:$Unavailable
    $color=switch($model.Color){'Good'{[Drawing.Color]::FromArgb(135,211,159)};'Error'{[Drawing.Color]::FromArgb(255,135,140)};'Warning'{[Drawing.Color]::FromArgb(255,185,95)};'Checking'{[Drawing.Color]::FromArgb(125,185,250)};default{[Drawing.Color]::FromArgb(153,169,190)}}
    Set-LauncherUiProperty $Ui.EndpointStatus Text $model.Text
    Set-LauncherUiProperty $Ui.EndpointStatus ForeColor $color
    if($Ui.EndpointTip -and $Ui.EndpointDetail -cne $model.Detail){$Ui.EndpointTip.SetToolTip($Ui.EndpointStatus,$model.Detail);$Ui.EndpointDetail=$model.Detail}
}
function Open-HybridAppForSetup {
    param([string]$Package,$App)
    $App.Ready=$false;$App.LinkSentUtc=$null;$App.JoiningUtc=$null
    Enter-EmulatorLoadingSlot
    $App.OpenRequestUtc=[datetime]::UtcNow;$App.OpenedUtc=$App.OpenRequestUtc
    $App.AttemptId=[guid]::NewGuid().ToString('N')
    Invoke-Ld -Arguments @('runapp','--index',"$InstanceIndex",'--packagename',$Package)|Out-Null
    $App.Opened=$true
    $App.RecoveryCheckUtc=$null;$script:AppWindowSnapshotTicks=0;$script:HybridCapture=$null
    $App.RecoveryPending=$false;$App.RecoveryCloseCompleted=$false;$App.RecoveryReason=''
}
function Register-AppAttemptFailure {
    param([string]$Package=$Config.GamePackage,[string]$Reason,[string]$AttemptKey='')
    Sync-AppCrashBoot -BootIdentity ([long]$script:CurrentEmulatorInstance.ProcessId)
    if(-not $script:AppAttemptFailureCounts){$script:AppAttemptFailureCounts=@{}}
    if(-not $script:AppFailureLastAttempt){$script:AppFailureLastAttempt=@{}}
    if(-not $script:AppFailureLastReason){$script:AppFailureLastReason=@{}}
    if($AttemptKey -and $script:AppFailureLastAttempt[$Package] -ceq $AttemptKey){return}
    if($AttemptKey){$script:AppFailureLastAttempt[$Package]=$AttemptKey}
    $count=1+[int]$script:AppAttemptFailureCounts[$Package];$script:AppAttemptFailureCounts[$Package]=$count
    $script:AppFailureLastReason[$Package]=$Reason
    $limit=3;if($Config.AppAttemptFailureLimit){$limit=[int]$Config.AppAttemptFailureLimit}
    $Config=$Config.Clone();$Config.GamePackage=$Package
    Write-FlowStatus "Failed attempt $count/${limit}: $Reason" -Key Failure
    if($count -ge $limit){$script:AppAttemptReplacementPending=$Package}
}
function Get-LauncherEndpointUiModel {
    param($Endpoint,[bool]$Running,[switch]$Resetting,[switch]$Unavailable,[datetime]$Now=[datetime]::UtcNow)
    if($Running -and $Ui.VpnOnlyRun){return @{Text='Roblox endpoint: off (VPN only)';Color='Neutral';Detail='VPN-only mode does not query game accounts.'}}
    $last=''
    if($Endpoint -and [long]$Endpoint.LastSuccessTicks -gt 0){
        try{$last=[datetime]::new([long]$Endpoint.LastSuccessTicks,[DateTimeKind]::Utc).ToLocalTime().ToString('HH:mm:ss')}catch{}
    }
    $suffix=if($last){" | last success $last"}else{''}
    if(-not $Running){return @{Text=('Roblox endpoint: stopped'+$suffix);Color='Neutral';Detail='No requests are sent while the tool is stopped.'}}
    if($Resetting){return @{Text='Roblox endpoint: paused during reset';Color='Neutral';Detail='Requests resume during normal game checks.'}}
    if($Unavailable){return @{Text=('Roblox endpoint: status unavailable'+$suffix);Color='Warning';Detail='Waiting for the worker status update.'}}
    if(-not $Endpoint){return @{Text='Roblox endpoint: waiting for request status';Color='Neutral';Detail='No request result has been received from the workers yet.'}}
    $detail=[string]$Endpoint.Error
    if($Endpoint.RateLimit){$detail+="`r`nLast reported request limit: $($Endpoint.RateLimit)"}
    if($Endpoint.RateRemaining -ne $null -and [string]$Endpoint.RateRemaining -ne ''){$detail+="`r`nRequests remaining in that response: $($Endpoint.RateRemaining)"}
    $detail+="`r`nTotal HTTP requests this run: $($Endpoint.RequestCount)"
    if($Endpoint.InFlight){return @{Text=('Roblox endpoint: requesting...'+$suffix);Color='Checking';Detail=$detail.Trim()}}
    if($Endpoint.State -eq 'Error'){
        $detail+="`r`nEndpoint cleanup is paused. Android monitoring continues. Failed requests retry every second."
        $retry=0
        if([long]$Endpoint.NextRequestTicks -gt $Now.Ticks){$retry=[int][math]::Ceiling(([long]$Endpoint.NextRequestTicks-$Now.Ticks)/[double][timespan]::TicksPerSecond)}
        $state=if([int]$Endpoint.HttpStatus -eq 429){'rate limited (HTTP 429)'}elseif([int]$Endpoint.HttpStatus -gt 0){"failed (HTTP $($Endpoint.HttpStatus))"}else{'request failed'}
        $wait=if($retry -gt 0){" | retry in ${retry}s"}else{' | waiting to retry'}
        return @{Text=("Roblox endpoint: $state"+$wait+$suffix);Color='Error';Detail=$detail.Trim()}
    }
    if($Endpoint.State -eq 'Success' -and [int]$Endpoint.HttpStatus -eq 200 -and [long]$Endpoint.LastSuccessTicks -gt 0 -and [int]$Endpoint.RequestedCount -gt 0 -and $Endpoint.ReturnedCount -eq $Endpoint.RequestedCount){
        if([long]$Endpoint.FreshUntilTicks -gt 0 -and $Now.Ticks -gt [long]$Endpoint.FreshUntilTicks){return @{Text=('Roblox endpoint: no recent response'+$suffix);Color='Warning';Detail=$detail.Trim()}}
        return @{Text=("Roblox endpoint: OK (HTTP 200)"+$suffix+" | $($Endpoint.ReturnedCount)/$($Endpoint.RequestedCount) accounts");Color='Good';Detail=$detail.Trim()}
    }
    if($Endpoint.State -eq 'Incomplete'){
        return @{Text=("Roblox endpoint: incomplete response ($($Endpoint.ReturnedCount)/$($Endpoint.RequestedCount) accounts)"+$suffix);Color='Warning';Detail=$detail.Trim()}
    }
    return @{Text=('Roblox endpoint: waiting for the first successful request'+$suffix);Color='Neutral';Detail=$detail.Trim()}
}
function Reset-HybridAppForRecovery {
    param([string]$Package,$App,[string]$Reason)
    $App.RecoveryPending=$true;$App.RecoveryReason=$Reason;$App.NeedsFreshJoin=$true
    if($script:PoolRole -eq 'Setup'){Register-GameAttemptFailure -Reason $Reason}
    $App.Ready=$false;$App.AttemptId=$null;$App.LinkSentUtc=$null;$App.JoiningUtc=$null;$App.Opened=$false;$App.OpenedUtc=$null;$App.OpenRequestUtc=$null;$App.NegativeCount=0;$App.LastNegativeTicks=0L;$App.RecoveryCheckUtc=$null
    $script:AppWindowSnapshotTicks=0;$script:HybridCapture=$null
    $script:PoolActivePackage=$Package;$script:RecoveryScope='Game'
    if($script:PoolRole -eq 'Monitor'){
        $null=Request-MonitorQuickRecovery -Package $Package
        Assert-PoolSetupTurn
    }
    if($App.CleanupCloseCompleted){$App.CleanupCloseCompleted=$false;$App.RecoveryCloseCompleted=$true;return}
    if(-not (Test-EmulatorResponsive)) {
        Close-NoRootManagedInstance
        $failure=[OperationCanceledException]::new('Android is not responding. The emulator is closed and queued for a fresh setup turn.')
        $failure.Data['PoolNeedsSetup']=$true;throw $failure
    }
    Invoke-Ld -Arguments @('killapp','--index',"$InstanceIndex",'--packagename',$Package)|Out-Null
    $App.RecoveryCloseCompleted=$true
    Write-FlowStatus ($Reason+' App closed; reopening through setup.') -Key Recovery
}
function Get-AppAttemptFailureKey {
    param([string]$Package=$Config.GamePackage)
    if(-not $script:HybridApps -or -not $script:HybridApps.ContainsKey($Package)){return ''}
    $app=$script:HybridApps[$Package]
    if($app.AttemptId){return [string]$app.AttemptId}
    if($app.LinkSentUtc){return 'Join|'+$app.LinkSentUtc.Ticks}
    if($app.OpenRequestUtc){return 'Open|'+$app.OpenRequestUtc.Ticks}
    return ''
}
function Complete-HybridServerLinkDispatch {
    $now=[datetime]::UtcNow
    if($script:HybridApps -and $script:HybridApps.ContainsKey($Config.GamePackage)){
        $app=$script:HybridApps[$Config.GamePackage];$app.LinkSentUtc=$now;$app.JoiningUtc=$null;$app.OpenRequestUtc=$null
    }
    if($null -eq $script:GameLinkSentAt){$script:GameLinkSentAt=@{}}
    $script:GameLinkSentAt[$Config.GamePackage]=$now
}
function Get-HybridPresence {
    param([string]$Package=$Config.GamePackage)
    Initialize-HybridStatusNative
    $accounts=Get-HybridSavedAccounts;$key="$InstanceIndex|$Package"
    if(-not $accounts.ContainsKey($key)){return @{Available=$false;Type=-1;SampleTicks=0L;Error='Saved user ID is missing for this app.'}}
    $ids=[long[]]@($accounts.Values|Sort-Object -Unique)
    return [LauncherPcPresence]::Get([long]$accounts[$key],$ids,[math]::Max(1,[int]$Config.RobloxEndpointInterval),[string]$Config.StopFilePath,[string]$Config.RobloxEndpointProxy)
}
function Resolve-HybridGameStatusReadFailure {
    param([Exception]$Failure)
    if($script:PoolRole -notin @('Monitor','Setup') -or $script:PendingInstanceRestoration -or $script:PendingEmulatorRestore -or $script:ReplacementFileTransaction){return $false}
    $read=$Failure
    for($depth=0;$read -and $depth -lt 12;$depth++){
        if($read -is [OperationCanceledException] -or $read -is [Management.Automation.PipelineStoppedException]){return $false}
        if($read.Data['GameStatusReadFailed']){break}
        $read=$read.InnerException
    }
    if(-not $read -or -not $read.Data['GameStatusReadFailed']){return $false}
    $package=[string]$read.Data['GamePackage'];if(-not $package){$package=[string]$script:PoolActivePackage};if(-not $package){$package=[string]$Config.GamePackage}
    if($Config.GamePackages -cnotcontains $package -or -not $script:CurrentEmulatorInstance){return $false}
    $Config=$Config.Clone();$Config.GamePackage=$package;$Config.LauncherPackage=$package;$script:PoolActivePackage=$package
    $apps=Get-HybridAppState $script:CurrentEmulatorInstance;$app=$apps[$package]
    $script:AppWindowSnapshotTicks=0
    if($script:HybridPresenceSamples){$script:HybridPresenceSamples.Remove($package)}
    $null=Publish-GameAppObservation 'Unknown';$app.LastState='Unknown'
    if($read.Data['AndroidServiceReadFailed']){
        if($script:PoolRole -eq 'Monitor'){Assert-PoolSetupTurn}
        $timeout=30;if($Config.AppStateRecoveryTimeout){$timeout=[int]$Config.AppStateRecoveryTimeout}
        if(-not $app.RecoveryCheckUtc){$app.RecoveryCheckUtc=[datetime]::UtcNow;Write-FlowStatus "Android services unavailable. Retrying for ${timeout}s before restarting this emulator." -Key AndroidServiceRecovery -Emulator}
        if(([datetime]::UtcNow-$app.RecoveryCheckUtc).TotalSeconds -lt $timeout){Wait-FlowPause ([math]::Max(1,[int]$Config.PollInterval));return $true}
        if(-not $Config.LauncherVpnOnly){
            if(-not $app.AttemptId){$app.AttemptId=[guid]::NewGuid().ToString('N')}
            Register-GameAttemptFailure -Reason "Android services remained unavailable for ${timeout}s."
        }
        Write-FlowStatus 'Android services did not recover. Closing this emulator for a fresh startup.' -Key AndroidServiceRecovery -Emulator
        Close-NoRootManagedInstance
        $app.RecoveryCheckUtc=$null;$app.AttemptId=$null
        $signal=[OperationCanceledException]::new('Android service timeout. This emulator will reopen through normal setup.');$signal.Data['PoolNeedsSetup']=$true;throw $signal
    }
    $result=Confirm-HybridUnavailableAppState 'Unknown' $package $app $read.Message
    if($result -eq 'Recovered'){Open-HybridAppForSetup $package $app}
    return $true
}
function Get-LauncherEndpointSnapshot {
    if('LauncherPcPresence' -as [type]){return [LauncherPcPresence]::Snapshot()}
    return @{State='Waiting';InFlight=$false;LastSuccessTicks=0L;RequestCount=0L}
}
function Get-HybridMarkerBounds {
    param([string]$Windows,[string]$Package)
    $owner='\bpackage='+[regex]::Escape($Package)+'(?:\s|$)'
    $blocks=[regex]::Matches($Windows,'(?ms)^\s*Window #\d+\s+Window\{[^\r\n]*\}:(?<body>.*?)(?=^\s*Window #\d+\s+Window\{|^\s*mGlobalConfiguration=|\z)')
    $selected=$null;$best=-1
    foreach($block in $blocks){
        $body=$block.Groups['body'].Value
        if($body -cnotmatch $owner -or $body -match '\bty=(?:APPLICATION_OVERLAY|SYSTEM_ALERT)\b' -or $body -notmatch '\bmHasSurface=true\b' -or $body -notmatch '(?m)^\s*isVisible=true\s*$'){continue}
        $frame=[regex]::Match($body,'\bmFrame=\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]')
        if(-not $frame.Success){continue}
        $x=[int]$frame.Groups[1].Value;$y=[int]$frame.Groups[2].Value
        $width=[int]$frame.Groups[3].Value-$x;$height=[int]$frame.Groups[4].Value-$y
        if($width -lt 32 -or $height -lt 32){continue}
        $native=$block.Value -match ('(?m)^\s*Window #\d+\s+Window\{[^\r\n]*'+[regex]::Escape($Package)+'/com[.]roblox[.]client[.]ActivityNativeMain(?:\s|\})')
        $rank=if($native){2}else{1}
        if($rank -gt $best){$selected=@($x,$y,$width,$height);$best=$rank}
    }
    return $selected
}
function Update-LauncherEarlyDisconnectState {
    param([string]$Package,[string]$State)
    if($Config.LauncherVpnOnly){return}
    if(-not $script:EarlyDisconnectTracking){$script:EarlyDisconnectTracking=@{}}
    if(-not $script:EarlyDisconnectTracking.ContainsKey($Package)){$script:EarlyDisconnectTracking[$Package]=@{Count=0;JoinedUtc=$null;Boot=0L}}
    $entry=$script:EarlyDisconnectTracking[$Package]
    $boot=if($script:CurrentEmulatorInstance){[long]$script:CurrentEmulatorInstance.ProcessId}else{[long]$script:AppDataBootIdentity}
    if($boot -gt 0 -and $entry.Boot -ne $boot){$entry.JoinedUtc=$null;$entry.Boot=$boot}
    $window=300;if($Config.EarlyDisconnectWindowSeconds){$window=[int]$Config.EarlyDisconnectWindowSeconds}
    $limit=1;if($Config.EarlyDisconnectFailureLimit){$limit=[int]$Config.EarlyDisconnectFailureLimit}
    $now=Get-LauncherEarlyDisconnectTime
    if($State -ceq 'InGame'){
        if(-not $entry.JoinedUtc){$entry.JoinedUtc=$now}
        if(($now-$entry.JoinedUtc).TotalSeconds -ge $window -and $entry.Count -gt 0){
            $entry.Count=0
            Write-FlowStatus "Stayed in game for ${window}s. Early-disconnect count reset." -Key EarlyDisconnect
        }
        return
    }
    if($State -cnotin @('Disconnected','Home')){$entry.JoinedUtc=$null;return}
    if(-not $entry.JoinedUtc){return}
    $elapsed=[math]::Max(0,($now-$entry.JoinedUtc).TotalSeconds);$entry.JoinedUtc=$null
    if($elapsed -ge $window){
        if($entry.Count -gt 0){$entry.Count=0;Write-FlowStatus "Stayed in game for ${window}s. Early-disconnect count reset." -Key EarlyDisconnect}
        return
    }
    $entry.Count=1+[int]$entry.Count
    Write-FlowStatus ("Early disconnect $($entry.Count)/${limit} after $([int][math]::Floor($elapsed))s in game (window: ${window}s).") -Key EarlyDisconnect
    if($entry.Count -ge $limit -and -not $script:EarlyDisconnectRestorationPending){
        $script:EarlyDisconnectRestorationPending=@{Package=$Package;Reason="Early disconnect limit reached: $($entry.Count)/$limit disconnects within ${window}s of joining."}
    }
}

function Get-DiskBackupRoot {
    param($Settings=$Config)
    return (Join-Path ((Get-LauncherConfigRoot $Settings.ConfigFilePath)) 'backup')
}
function Test-NoRootAppCrashLimit {
    param($Instance)
    if(-not $Instance -or -not $Instance.AndroidStarted -or $Instance.ProcessId -le 0){return}
    Sync-AppCrashBoot -BootIdentity $Instance.ProcessId
    if(-not $script:AppCrashRestartPending){
        $interval=[math]::Max(1,[int]$Config.GameCheckInterval)
        if($script:NoRootCrashCheckTicks -gt 0 -and ([Diagnostics.Stopwatch]::GetTimestamp()-$script:NoRootCrashCheckTicks)/[double][Diagnostics.Stopwatch]::Frequency -lt $interval){return}
        try{
            $windows=Get-HybridWindowSnapshot
            if($windows -notmatch 'WINDOW MANAGER WINDOWS|mCurrentFocus=' -or $windows -match 'DUMP TIMEOUT'){throw 'Android window state is unavailable.'}
            $packages=@(Get-AppCrashPackagesFromWindows -Windows $windows -Packages $Config.GamePackages)
            Update-AppCrashObservations -Packages $packages
            $script:NoRootCrashCheckUnavailable=$false
        }catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch [OperationCanceledException]{throw}
        catch{
            if(-not $script:NoRootCrashCheckUnavailable){Write-FlowStatus 'Crash check unavailable. Will retry; crash count kept.'}
            $script:NoRootCrashCheckUnavailable=$true
        }finally{$script:NoRootCrashCheckTicks=[Diagnostics.Stopwatch]::GetTimestamp()}
    }
    if($script:AppCrashRestartPending){
        $package=[string]$script:AppCrashRestartPending
        $count=[int]$script:AppCrashCounts[$package]
        $script:PendingInstanceRestoration=$true
        Set-EmulatorLiveObservation -AppState Crashed -Package $package
        Request-InstanceRestoration "Android crash limit reached ($count/$($Config.AppCrashLimit))."
    }
}
function Save-OfflineEmulatorBackup {
    param($Settings,[int]$Id,$Sources,$Accounts)
    $Config=$Settings;$InstanceIndex=$Id
    if($Id -le 0){throw 'LDPlayer 0 is not an account backup target.'}
    foreach($package in $Settings.GamePackages){if(-not $Accounts[$package] -or @($Accounts[$package].Missing).Count){throw 'Native backup preflight has not passed.'}}
    $existing=Get-DiskBackupEntry $Settings $Id;if(Test-LauncherNativeBackup $existing){return}
    Assert-LauncherBackupInstanceClosed $Settings $Id
    $liveData=Join-Path $Settings.LdPlayerInstallPath "vms/leidian$Id/data.vmdk";if([IO.Path]::GetFullPath($liveData) -ine [IO.Path]::GetFullPath($Sources['data.vmdk'])){throw "LDPlayer $Id needs its live instance files before a native backup can be created. The earlier backup was kept."}
    if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before applying backup settings.')}
    Apply-LauncherBackupConfig $Settings $Id
    $sourceLocks=[Collections.Generic.List[IDisposable]]::new()
    try{
    foreach($path in @($liveData,(Join-Path $Settings.LdPlayerInstallPath "vms/leidian$Id/sdcard.vmdk"),(Join-Path $Settings.LdPlayerInstallPath "vms/leidian$Id/leidian.vbox"),(Join-Path $Settings.LdPlayerInstallPath "vms/config/leidian$Id.config"))){$sourceLocks.Add((Lock-LauncherBackupSource $path))}
    Assert-LauncherBackupInstanceClosed $Settings $Id
    $root=Get-DiskBackupRoot $Settings;[IO.Directory]::CreateDirectory($root)|Out-Null;Protect-DiskBackupDirectory $root;$token=[guid]::NewGuid().ToString('N');$generation='g-'+$token;$stage=Join-Path $root ('.native-'+$Id+'-'+$token);$target=Join-Path $root "$Id";Assert-LauncherManagedPath $stage $root;Assert-LauncherManagedPath $target $root;[IO.Directory]::CreateDirectory($stage)|Out-Null;Protect-DiskBackupDirectory $stage
    $apps=@{};$disk=[LauncherOfflineDisk]::new($liveData)
    try{foreach($package in $Settings.GamePackages){$apps[$package]=@{Profile=$Accounts[$package].Profile;CoreProof=@(Get-LauncherNativeCoreProof $disk $package)}}}finally{$disk.Dispose()}
    $archive=Join-Path $stage 'instance.ldbk';$published='';$manifestPath=Join-Path $target 'manifest.json';$previous=''
    try{
        Write-Host "LDPlayer $Id : creating native instance backup..."
        $null=Invoke-LauncherNativeArchiveCommand $Settings backup $Id $archive $stage ([string]$Settings.StopFilePath)
        Assert-LauncherBackupInstanceClosed $Settings $Id
        $backup=@{Manifest=@{Apps=$apps}};Test-LauncherNativeRestoredAccounts $Settings $liveData $backup $stage
        $filesystem=Complete-LauncherNativeBackupFilesystem $Settings $archive $stage $apps;$layout=$filesystem.Layout;$apps=$filesystem.Apps;$backup=@{Manifest=@{Apps=$apps}}
        if($layout.DataOffset -ge 0){$nativeDisk=[LauncherOfflineDisk]::new($archive,[long]$layout.DataOffset,[long]$layout.DataLength);try{foreach($package in $Settings.GamePackages){$actual=@(Get-LauncherNativeCoreProof $nativeDisk $package);foreach($file in $apps[$package].CoreProof){$match=@($actual|Where-Object RelativePath -ceq $file.RelativePath);if($match.Count -ne 1 -or $match[0].Length -ne $file.Length -or $match[0].Sha256 -cne $file.Sha256){throw "Native archive session verification failed for $package."}}}}finally{$nativeDisk.Dispose()}}
        if($layout.DataOffset -lt 0){
            $check=Join-Path $stage 'targeted-check';[IO.Directory]::CreateDirectory($check)|Out-Null
            $result=Invoke-LauncherOfflineTool (Get-LauncherNativeArchiveTool $Settings) @('e','-y',('-o'+$check),'--',$archive,'data.vmdk') $stage ([string]$Settings.StopFilePath) 900
            if($result.ExitCode){throw 'The native backup could not be opened for targeted session verification.'}
            Test-LauncherNativeRestoredAccounts $Settings (Join-Path $check 'data.vmdk') $backup $check;[IO.Directory]::Delete($check,$true)
        }
        Assert-LauncherBackupInstanceClosed $Settings $Id
        Flush-ReplacementFile $archive;[IO.Directory]::CreateDirectory($target)|Out-Null;Protect-DiskBackupDirectory $target;$published=Join-Path $target $generation;[IO.Directory]::Move($stage,$published)
        $previous=if([IO.File]::Exists($manifestPath)){[IO.File]::ReadAllText($manifestPath)}else{''}
        Write-TemplateStageManifest $manifestPath @{Version=5;Kind='NativeInstanceBackup';OwnerId=$Id;SourceId=$Id;Archive=($generation+'/instance.ldbk');ArchiveBytes=([IO.FileInfo](Join-Path $published 'instance.ldbk')).Length;SavedUtc=[datetime]::UtcNow.ToString('o');Packages=@($Settings.GamePackages);Apps=$apps;FilesystemMetadataChecked=$true;JournalRecovered=[bool]$filesystem.Recovered}
        $null=Get-DiskBackupEntry $Settings $Id -Verify
        Write-Host "LDPlayer $Id : native backup saved."
    }catch{
        $failure=$_;if($published){if($previous){Write-TemplateStageManifest $manifestPath (ConvertFrom-Json $previous)}elseif([IO.File]::Exists($manifestPath)){[IO.File]::Delete($manifestPath)};Assert-LauncherManagedPath $published $root;if([IO.Directory]::Exists($published)){[IO.Directory]::Delete($published,$true)}};throw $failure
    }finally{if([IO.Directory]::Exists($stage)){[IO.Directory]::Delete($stage,$true)}}
    }finally{foreach($lock in $sourceLocks){$lock.Dispose()}}
}
function Get-LauncherTemplateFileStatus {
    param($Settings)
    $install=[string]$Settings.LdPlayerInstallPath
    if(-not $install -and $Settings.LdConsolePath){$install=[IO.Path]::GetDirectoryName([string]$Settings.LdConsolePath)}
    if(-not $install){$install='C:\LDPlayer\LDPlayer9'}
    $install=[IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($install.Trim('"')))
    $vms=Join-Path $install 'vms';$vm=Join-Path $vms 'leidian0';$config=Join-Path $vms 'config\leidian0.config'
    Assert-LauncherManagedPath $vms $install
    $missing=New-Object 'System.Collections.Generic.List[string]'
    $registration=$null
    foreach($name in @('leidian.vbox','leidian.vbox-prev','.joiner-recovered.vbox')){
        $candidate=Join-Path $vm $name;Assert-LauncherManagedPath $candidate $vms
        if([IO.File]::Exists($candidate) -and ([IO.FileInfo]$candidate).Length -gt 0){$registration=$candidate;break}
    }
    if(-not $registration){$missing.Add((Join-Path $vm 'leidian.vbox'))}
    $data=Join-Path $vm 'data.vmdk';$sd=Join-Path $vm 'sdcard.vmdk'
    foreach($path in @($data,$sd,$config)){
        Assert-LauncherManagedPath $path $vms
        if(-not [IO.File]::Exists($path) -or ([IO.FileInfo]$path).Length -le 0){$missing.Add($path)}
    }
    $message=''
    if($missing.Count){
        $message="LDPlayer 0 is missing required template files (or they are empty):`r`n`r`n"+($missing.ToArray() -join "`r`n")+"`r`n`r`nRestore these files before using Reset."
        if(-not $registration){$message+="`r`nOpen LDPlayer 0 once to generate its VM registration, then close it before using Reset."}
    }
    return @{Missing=$missing.ToArray();Message=$message;Template=@{Root=$vm;VmDirectory=$vm;ConfigFile=$config;Files=@($data,$sd,$registration,$config);DataFile=$data;SdFile=$sd;VmFile=$registration}}
}
function Clear-LegacyDiskBackupState {
    $directory=(Get-LauncherConfigRoot $Config.ConfigFilePath)
    $legacy=Join-Path $directory 'app-data'
    if([IO.Directory]::Exists($legacy)){
        Assert-LauncherManagedPath $legacy $directory
        foreach($item in @(Get-ChildItem -LiteralPath $legacy -Recurse -Force)){Assert-LauncherManagedPath $item.FullName $legacy}
        [IO.Directory]::Delete($legacy,$true)
    }
    foreach($folder in @(Get-ChildItem -LiteralPath $Config.RestoreStateDirectory -Directory -ErrorAction SilentlyContinue|Where-Object{$_.Name -match '^offline-read-[a-f0-9]{32}$'})){
        Assert-LauncherManagedPath $folder.FullName $Config.RestoreStateDirectory
        foreach($item in @(Get-ChildItem -LiteralPath $folder.FullName -Recurse -Force)){Assert-LauncherManagedPath $item.FullName $Config.RestoreStateDirectory}
        [IO.Directory]::Delete($folder.FullName,$true)
    }
}
function Protect-DiskBackupDirectory {
    param([string]$Path)
    $directory=[IO.DirectoryInfo]::new($Path);$section=[Security.AccessControl.AccessControlSections]::Access
    if($PSVersionTable.PSVersion.Major -ge 6){$security=[IO.FileSystemAclExtensions]::GetAccessControl($directory,$section)}else{$security=$directory.GetAccessControl($section)}
    $user=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $security.SetSecurityDescriptorSddlForm("D:P(A;OICI;FA;;;$user)(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)",$section)
    if($PSVersionTable.PSVersion.Major -ge 6){[IO.FileSystemAclExtensions]::SetAccessControl($directory,$security)}else{$directory.SetAccessControl($security)}
}

function Update-DiskBackupWarningUi {
    if(-not $Ui -or -not $Ui.Form){return}
    $path=Join-Path $Ui.Directory 'backup-warning.json'
    if(-not [IO.File]::Exists($path)){Reset-DiskBackupWarningUi;return}
    try{$notice=ConvertFrom-Json ([IO.File]::ReadAllText($path))}catch{return}
    if(-not $Ui.DiskBackupWarningActive){$Ui.DiskBackupBeforeText=$Ui.Backup.Text;$Ui.DiskBackupBeforeColor=$Ui.Backup.ForeColor;$Ui.DiskBackupWarningActive=$true}
    Set-LauncherUiProperty $Ui.Backup Text 'Backup blocked: account details are missing. See warning and live log.'
    Set-LauncherUiProperty $Ui.Backup ForeColor ([Drawing.Color]::FromArgb(255,185,95))
    if($notice.Token -and $Ui.LastDiskBackupWarning -cne $notice.Token){
        $Ui.LastDiskBackupWarning=$notice.Token
        Show-DiskBackupWarning -Message ([string]$notice.Message)
        Clear-DiskBackupNotice @{ConfigFilePath=$Ui.ConfigPath} ([string]$notice.Token)
        Reset-DiskBackupWarningUi
    }
}
function Show-DiskBackupWarning {
    param([string]$Message)
    [Windows.Forms.MessageBox]::Show($Ui.Form,$Message,'Backup blocked',[Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
}
function Set-DiskBackupNotice {
    param([string[]]$Issues)
    $directory=(Get-LauncherConfigRoot $Config.ConfigFilePath)
    $notice=@{Token=[guid]::NewGuid().ToString('N');Message=('No new backups were created. Missing or unreadable packages/account data:'+"`r`n`r`n"+($Issues -join "`r`n")+"`r`n`r`nInstall missing packages or log in to the affected game apps. Close the affected emulators, then start again.");CreatedUtc=[datetime]::UtcNow.ToString('o')}
    Write-TemplateStageManifest (Join-Path $directory 'backup-warning.json') $notice
}
function Get-DiskBackupEntry {
    param($Settings=$Config,[int]$Id=$InstanceIndex,[switch]$Verify,[switch]$RequireHashes)
    if($Settings.NativeExportToken -and $script:NativeExportBackups -and $script:NativeExportBackups.Token -ceq $Settings.NativeExportToken -and $script:NativeExportBackups.Entries.ContainsKey($Id)){return $script:NativeExportBackups.Entries[$Id]}
    $root=Get-DiskBackupRoot $Settings;$directory=Join-Path $root "$Id";Assert-LauncherManagedPath $directory $root;$path=Join-Path $directory 'manifest.json'
    if(-not [IO.File]::Exists($path)){return $null};$entry=ConvertFrom-Json ([IO.File]::ReadAllText($path))
    if($entry.Kind -cne 'NativeInstanceBackup'){return $null}
    if($entry.Version -ne 5 -or $Id -le 0 -or $entry.OwnerId -ne $Id -or $entry.Archive -cnotmatch '^g-[a-f0-9]{32}/instance\.ldbk$' -or [long]$entry.ArchiveBytes -lt 32){throw "Native backup $Id has invalid metadata."}
    $archive=Join-Path $directory $entry.Archive;Assert-LauncherManagedPath $archive $directory
    if(-not [IO.File]::Exists($archive) -or ([IO.FileInfo]$archive).Length -ne [long]$entry.ArchiveBytes){throw "Native backup $Id is incomplete. Existing recovery records were kept."}
    foreach($package in @($Settings.GamePackages)){
        if($package -notmatch '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$' -or -not $entry.Apps.$package -or @($entry.Apps.$package.CoreProof).Count -lt 3){throw "Native backup $Id has incomplete account metadata."}
        foreach($file in @($entry.Apps.$package.CoreProof)){Assert-LauncherSessionRelativePath ([string]$file.RelativePath);if($file.Sha256 -notmatch '^[A-Fa-f0-9]{64}$' -or [long]$file.Length -lt 0){throw 'Invalid targeted session proof in native backup.'}}
    }
    if($Verify -or $RequireHashes){$null=Assert-LauncherNativeArchive $Settings $archive $directory ([string]$Settings.StopFilePath)}
    return @{Directory=$directory;Manifest=$entry;ArchivePath=$archive}
}
function Update-LauncherTemplateWarningUi {
    if(-not $Ui -or -not $Ui.Form){return}
    try{
        $settings=Read-LauncherUiConfig $Ui.ConfigPath
        $status=Get-LauncherTemplateFileStatus $settings
        if(-not $status.Missing.Count){return}
        Set-LauncherUiProperty $Ui.Backup Text ('Reset unavailable: LDPlayer 0 template files are missing or empty. '+($status.Missing -join '; '))
        Set-LauncherUiProperty $Ui.Backup ForeColor ([Drawing.Color]::FromArgb(255,185,95))
    }catch{
        Set-LauncherUiProperty $Ui.Backup Text ('Reset template check: '+$_.Exception.Message)
        Set-LauncherUiProperty $Ui.Backup ForeColor ([Drawing.Color]::FromArgb(255,185,95))
    }
}
function Assert-AllBackupEmulatorsClosed {
    param($Settings=$Config)
    Initialize-OfflineDiskNative
    [LauncherOfflineSession]::AssertAllClosed()
    $inventory=Get-BootInventory $Settings
    foreach($entry in $inventory.Values){if($entry.ProcessId -gt 0 -or $entry.AndroidStarted -or $entry.UiProcessId -gt 0 -or $entry.VmProcessId -gt 0){throw 'An emulator is still running. Backup requires every instance, including excluded IDs and template 0, to be closed.'}}
}
function Clear-DiskBackupNotice {
    param($Settings=$Config,[string]$Token)
    $path=Join-Path (Get-LauncherConfigRoot $Settings.ConfigFilePath) 'backup-warning.json'
    if(-not [IO.File]::Exists($path)){return}
    if($Token){try{$notice=ConvertFrom-Json ([IO.File]::ReadAllText($path));if($notice.Token -cne $Token){return}}catch{return}}
    [IO.File]::Delete($path)
}
function Reset-DiskBackupWarningUi {
    if(-not $Ui.DiskBackupWarningActive){return}
    if($Ui.Backup.Text -like 'Backup blocked:*'){
        Set-LauncherUiProperty $Ui.Backup Text ([string]$Ui.DiskBackupBeforeText)
        Set-LauncherUiProperty $Ui.Backup ForeColor $Ui.DiskBackupBeforeColor
    }
    $Ui.DiskBackupWarningActive=$false
}
function Initialize-OfflineDiskNative {
if('LauncherSessionFiles' -as [type]){return};$gate=[string]::Intern('Launcher.SessionFiles.Native');[Threading.Monitor]::Enter($gate);try{if(-not ('LauncherSessionFiles' -as [type])){Add-Type -ReferencedAssemblies @('System.dll','System.Core.dll','System.Drawing.dll','System.IO.Compression.dll','System.IO.Compression.FileSystem.dll') -TypeDefinition @'
using System;
using System.IO;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Diagnostics;

public sealed partial class LauncherOfflineDisk : IDisposable {
    readonly FileStream file;
    readonly long physicalBase,physicalLength;readonly bool boundedPhysical;
    readonly long capacity, grain, directory;
    readonly int entries;
    readonly Dictionary<long,byte[]> tables=new Dictionary<long,byte[]>();
    readonly Dictionary<uint,byte[]> inodeCache=new Dictionary<uint,byte[]>();
    readonly Dictionary<uint,Dictionary<string,uint>> childCache=new Dictionary<uint,Dictionary<string,uint>>();
    readonly bool cacheMetadata;int cachedChildNames;
    long fsBase;
    int blockSize,inodeSize,descSize;
    uint inodesPerGroup;
    static ushort U16(byte[] b,int p){return BitConverter.ToUInt16(b,p);}
    static uint U32(byte[] b,int p){return BitConverter.ToUInt32(b,p);}
    static long U64(byte[] b,int p){ulong n=BitConverter.ToUInt64(b,p);if(n>Int64.MaxValue)throw new IOException("Disk offset exceeds supported range.");return (long)n;}
    public LauncherOfflineDisk(string path):this(path,false){}
    LauncherOfflineDisk(string path,bool writable):this(path,writable,0,-1){}
    public LauncherOfflineDisk(string path,long offset,long length):this(path,false,offset,length){}
    LauncherOfflineDisk(string path,bool writable,long sliceOffset,long length){
        cacheMetadata=!writable;
        file=new FileStream(path,FileMode.Open,writable?FileAccess.ReadWrite:FileAccess.Read,writable?FileShare.None:FileShare.Read);
        try {
            physicalBase=sliceOffset;boundedPhysical=length>=0;physicalLength=length<0?file.Length:length;if(sliceOffset<0||physicalLength<0||sliceOffset>file.Length-physicalLength)throw new IOException("Invalid native archive disk bounds.");
            byte[] h=Physical(0,80);
            if(Encoding.ASCII.GetString(h,0,4)!="KDMV"||(U32(h,8)&0x10000)!=0)throw new IOException("Unsupported VMDK layout.");
            capacity=checked(U64(h,12)*512);grain=checked(U64(h,20)*512);entries=checked((int)U32(h,44));directory=checked(U64(h,56)*512);
            if(grain<512||grain>16777216||entries<1||entries>1048576)throw new IOException("Invalid VMDK metadata.");
            byte[] mbr=Read(0,512);
            if(U16(mbr,510)!=0xaa55)throw new IOException("The data disk has no supported partition table.");
            long offset=checked((long)U32(mbr,470)*512);
            if(mbr[466]==0||offset<=0)throw new IOException("The Android data partition is missing.");
            byte[] sb=Read(offset+1024,1024);
            if(U16(sb,56)!=0xef53)throw new IOException("The Android data partition is unsupported.");
            fsBase=offset;uint shift=U32(sb,24);if(shift>6)throw new IOException("Invalid filesystem block size.");
            blockSize=1024<<(int)shift;inodesPerGroup=U32(sb,40);inodeSize=U16(sb,88);if(inodeSize==0)inodeSize=128;
            descSize=(U32(sb,96)&0x80)!=0?Math.Max(32,(int)U16(sb,254)):32;
            if(inodesPerGroup==0||inodeSize<128||inodeSize>blockSize||descSize>blockSize)throw new IOException("Invalid filesystem metadata.");
        }catch{file.Dispose();throw;}
    }
    byte[] Physical(long offset,int count){
        if(offset<0||count<0||offset>(boundedPhysical?physicalLength:file.Length)-count)throw new IOException("Incomplete disk read.");
        byte[] b=new byte[count];file.Position=checked(physicalBase+offset);int p=0;
        while(p<count){int n=file.Read(b,p,count-p);if(n==0)throw new IOException("Incomplete disk read.");p+=n;}return b;
    }
    byte[] Read(long offset,int count){
        if(offset<0||count<0||count>67108864||offset>capacity-count)throw new IOException("Invalid disk read.");
        byte[] b=new byte[count];int done=0;
        while(done<count){
            long number=(offset+done)/grain,within=(offset+done)%grain,gdi=number/entries;byte[] table;
            if(!tables.TryGetValue(gdi,out table)){
                uint sector=U32(Physical(directory+gdi*4,4),0);
                table=sector==0?new byte[entries*4]:Physical((long)sector*512,entries*4);
                if(tables.Count>=256)tables.Clear();tables[gdi]=table;
            }
            uint grainSector=U32(table,(int)(number%entries)*4);int amount=(int)Math.Min(count-done,grain-within);
            if(grainSector>1)Buffer.BlockCopy(Physical((long)grainSector*512+within,amount),0,b,done,amount);
            done+=amount;
        }return b;
    }
    byte[] Block(long number){return Read(checked(fsBase+number*blockSize),blockSize);}
    byte[] Inode(uint number){
        if(number==0)throw new IOException("Invalid inode.");
        byte[] cached;if(cacheMetadata&&inodeCache.TryGetValue(number,out cached))return cached;
        long group=(number-1)/inodesPerGroup,index=(number-1)%inodesPerGroup;
        byte[] desc=Read(fsBase+(blockSize==1024?2:1)*(long)blockSize+group*descSize,descSize);
        long table=U32(desc,8)+(descSize>=64?(long)U32(desc,40)*4294967296L:0);
        byte[] result=Read(checked(fsBase+table*blockSize+index*inodeSize),inodeSize);
        if(cacheMetadata&&inodeCache.Count<32768)inodeCache[number]=result;return result;
    }
    void Extents(byte[] tree,byte[] result,int budget){
        if(budget<0||U16(tree,0)!=0xf30a)throw new IOException("Invalid extent tree.");
        int count=U16(tree,2),depth=U16(tree,6);if(12+count*12>tree.Length)throw new IOException("Invalid extent count.");
        for(int i=0;i<count;i++){
            int p=12+i*12;
            if(depth>0){Extents(Block(U32(tree,p+4)+(long)U16(tree,p+8)*4294967296L),result,budget-1);continue;}
            long target=(long)U32(tree,p)*blockSize;int length=U16(tree,p+4);
            if(length>0x8000||target>=result.Length)continue;
            long physical=U32(tree,p+8)+(long)U16(tree,p+6)*4294967296L;
            int n=(int)Math.Min((long)length*blockSize,result.Length-target);
            byte[] bytes=Read(fsBase+physical*blockSize,n);Buffer.BlockCopy(bytes,0,result,(int)target,n);
        }
    }
    long Indirect(long number,long index,int depth){
        if(number==0)return 0;byte[] b=Block(number);long span=1;for(int i=1;i<depth;i++)span*=blockSize/4;
        long selected=U32(b,checked((int)(index/span)*4));return depth==1?selected:Indirect(selected,index%span,depth-1);
    }
    byte[] Data(uint number){
        byte[] inode=Inode(number);int mode=U16(inode,0)&0xf000;
        long size=U32(inode,4)+(mode==0x8000?(long)U32(inode,108)*4294967296L:0);
        if(size>67108864)throw new IOException("Account file exceeds the bounded read limit.");
        byte[] result=new byte[(int)size];
        if(mode==0xa000&&size<=60){Buffer.BlockCopy(inode,40,result,0,(int)size);return result;}
        if((U32(inode,32)&0x80000)!=0){byte[] tree=new byte[60];Buffer.BlockCopy(inode,40,tree,0,60);Extents(tree,result,5);}
        else for(long i=0;i*blockSize<size;i++){
            long block=0,n=i,per=blockSize/4;
            if(n<12)block=U32(inode,40+(int)n*4);
            else if((n-=12)<per)block=Indirect(U32(inode,88),n,1);
            else if((n-=per)<per*per)block=Indirect(U32(inode,92),n,2);
            else block=Indirect(U32(inode,96),n-per*per,3);
            if(block!=0)Buffer.BlockCopy(Block(block),0,result,(int)(i*blockSize),(int)Math.Min(blockSize,size-i*blockSize));
        }return result;
    }
    uint Child(uint number,string name){
        Dictionary<string,uint> children;uint found;
        if(cacheMetadata&&childCache.TryGetValue(number,out children)){if(children.TryGetValue(name,out found))return found;throw new FileNotFoundException("An account-data file is missing.");}
        if((U16(Inode(number),0)&0xf000)!=0x4000)throw new FileNotFoundException("An account-data directory is missing.");
        byte[] b=Data(number);children=new Dictionary<string,uint>(StringComparer.Ordinal);
        for(int p=0;p+8<=b.Length;){
            uint ino=U32(b,p);int length=U16(b,p+4),n=b[p+6];
            if(length<8||p+length>b.Length||n>length-8)throw new IOException("Invalid directory entry.");
            if(ino!=0){string child=Encoding.UTF8.GetString(b,p+8,n);if(children.ContainsKey(child))throw new IOException("Duplicate account-data directory entry.");children.Add(child,ino);}p+=length;
        }
        if(cacheMetadata&&children.Count<=200000){if(cachedChildNames+children.Count>200000){childCache.Clear();cachedChildNames=0;}childCache[number]=children;cachedChildNames+=children.Count;}
        if(children.TryGetValue(name,out found))return found;throw new FileNotFoundException("An account-data file is missing.");
    }
    byte[] Get(string path,int depth){
        if(depth>8)throw new IOException("Too many symbolic links.");
        var parts=new List<string>();foreach(string part in path.Split('/')){if(part==""||part==".")continue;if(part==".."){if(parts.Count>0)parts.RemoveAt(parts.Count-1);}else parts.Add(part);}
        uint ino=2;var prefix=new List<string>();
        for(int i=0;i<parts.Count;i++){
            ino=Child(ino,parts[i]);
            if((U16(Inode(ino),0)&0xf000)==0xa000){
                string target=Encoding.UTF8.GetString(Data(ino));
                if(target.StartsWith("/data/",StringComparison.Ordinal))target=target.Substring(6);
                else if(!target.StartsWith("/",StringComparison.Ordinal))target=String.Join("/",prefix.ToArray())+"/"+target;
                for(int j=i+1;j<parts.Count;j++)target+="/"+parts[j];return Get(target,depth+1);
            }prefix.Add(parts[i]);
        }return Data(ino);
    }
    public byte[] TryRead(string path){try{return Get(path,0);}catch(FileNotFoundException){return null;}}
    public void Dispose(){file.Dispose();}
}

public static class LauncherOfflineSession {
    public static void AssertAllClosed(){
        foreach(string name in new[]{"dnplayer","ld9boxheadless","ld9BoxSVC"})foreach(Process process in Process.GetProcessesByName(name)){
            using(process){if(!process.HasExited)throw new IOException("An LDPlayer process is running. No backup may be completed until all emulators are closed.");}
        }
    }
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int Row(IntPtr p,int n,IntPtr values,IntPtr names);
    [DllImport("winsqlite3.dll",CallingConvention=CallingConvention.Cdecl,EntryPoint="sqlite3_open_v2")]static extern int Open(IntPtr path,out IntPtr db,int flags,IntPtr vfs);
    [DllImport("winsqlite3.dll",CallingConvention=CallingConvention.Cdecl,EntryPoint="sqlite3_close")]static extern int Close(IntPtr db);
    [DllImport("winsqlite3.dll",CallingConvention=CallingConvention.Cdecl,EntryPoint="sqlite3_exec")]static extern int Exec(IntPtr db,[MarshalAs(UnmanagedType.LPStr)]string sql,Row callback,IntPtr p,out IntPtr error);
    [DllImport("winsqlite3.dll",CallingConvention=CallingConvention.Cdecl,EntryPoint="sqlite3_free")]static extern void Free(IntPtr p);
    public static string Read(string database){
        byte[] path=Encoding.UTF8.GetBytes(database+"\0");IntPtr memory=Marshal.AllocHGlobal(path.Length),db=IntPtr.Zero;
        try{
            Marshal.Copy(path,0,memory,path.Length);if(Open(memory,out db,1,IntPtr.Zero)!=0)throw new IOException("The offline session database could not be opened.");
            var found=new List<string>();
            Row callback=delegate(IntPtr p,int n,IntPtr values,IntPtr names){string hex=Marshal.PtrToStringAnsi(Marshal.ReadIntPtr(values))??"";found.Add(hex);return 0;};
            IntPtr error;int rc=Exec(db,"PRAGMA query_only=ON; SELECT hex(value) FROM cookies WHERE name='.ROBLOSECURITY' AND host_key IN ('.roblox.com','roblox.com') AND path='/';",callback,IntPtr.Zero,out error);
            if(error!=IntPtr.Zero)Free(error);if(rc!=0)throw new IOException("The offline session database could not be read.");
            string cookie="";
            foreach(string hex in found){
                if(hex.Length==0)continue;if(hex.Length>65536||hex.Length%2!=0)throw new IOException("Unsupported session value.");
                byte[] bytes=new byte[hex.Length/2];for(int i=0;i<bytes.Length;i++)bytes[i]=Convert.ToByte(hex.Substring(i*2,2),16);
                string value=new UTF8Encoding(false,true).GetString(bytes);
                foreach(char c in value)if(c<=32||c>=127)throw new IOException("Unsupported session value.");
                if(cookie.Length>0&&cookie!=value)throw new IOException("Conflicting offline session values.");cookie=value;
            }return cookie;
        }finally{if(db!=IntPtr.Zero)Close(db);Marshal.FreeHGlobal(memory);}
    }
    public static string CopyVerified(string source,string target,string stop,bool requireAllClosed){
        if(requireAllClosed)AssertAllClosed();
        using(var input=new FileStream(source,FileMode.Open,FileAccess.Read,FileShare.Read))
        using(var output=new FileStream(target,FileMode.Create,FileAccess.Write,FileShare.None))
        using(var sha=SHA256.Create()){
            byte[] buffer=new byte[1048576];int count;var watch=Stopwatch.StartNew();
            while((count=input.Read(buffer,0,buffer.Length))>0){
                if(!String.IsNullOrEmpty(stop)&&File.Exists(stop))throw new OperationCanceledException("Stopped while copying a backup disk.");
                if(requireAllClosed&&watch.ElapsedMilliseconds>=250){AssertAllClosed();watch.Restart();}
                output.Write(buffer,0,count);sha.TransformBlock(buffer,0,count,buffer,0);
            }
            sha.TransformFinalBlock(new byte[0],0,0);output.Flush(true);if(requireAllClosed)AssertAllClosed();
            return BitConverter.ToString(sha.Hash).Replace("-","");
        }
    }
}

public sealed class LauncherAppExportResult {
    public string Package,Archive,Sha256;
    public long Files,Directories,Links,Bytes,ArchiveBytes;
}

public sealed partial class LauncherOfflineDisk {
    sealed class ExportEntry {public uint Inode;public string Name;}
    sealed class ExportExtent {public long Logical,Physical,Count;public bool Empty;}
    sealed class ExportState {
        public Stream Output;public string Stop;public long Files,Directories,Links,Bytes;
        public string Package;
        public System.Collections.Generic.HashSet<uint> Active=new System.Collections.Generic.HashSet<uint>();
    }
    static void ExportCheck(string stop){if(!String.IsNullOrEmpty(stop)&&File.Exists(stop))throw new OperationCanceledException("App-data export cancelled. Partial files were kept in its incomplete folder.");}
    System.Collections.Generic.List<ExportEntry> ExportChildren(uint number){
        byte[] bytes=Data(number);var list=new System.Collections.Generic.List<ExportEntry>();var names=new System.Collections.Generic.HashSet<string>(StringComparer.Ordinal);
        var utf8=new UTF8Encoding(false,true);
        for(int p=0;p+8<=bytes.Length;){
            uint ino=U32(bytes,p);int length=U16(bytes,p+4),count=bytes[p+6];
            if(length<8||p+length>bytes.Length||count>length-8)throw new IOException("An app directory has invalid entries. Export was not marked complete.");
            if(ino!=0){
                string name=utf8.GetString(bytes,p+8,count);
                if(name!="."&&name!=".."){
                    if(name.Length==0||name.IndexOf('/')>=0||name.IndexOf('\0')>=0||!names.Add(name))throw new IOException("An app directory has an unsafe or repeated entry.");
                    list.Add(new ExportEntry{Inode=ino,Name=name});
                }
            }
            p+=length;
        }
        return list;
    }
    uint ExportResolve(string path,int depth){
        if(depth>8)throw new IOException("Too many symbolic links in the app directory path.");
        var parts=new System.Collections.Generic.List<string>();
        foreach(string part in path.Split('/')){if(part==""||part==".")continue;if(part==".."){if(parts.Count==0)throw new IOException("App directory escaped the data partition.");parts.RemoveAt(parts.Count-1);}else parts.Add(part);}
        uint ino=2;var prefix=new System.Collections.Generic.List<string>();
        for(int i=0;i<parts.Count;i++){
            ino=Child(ino,parts[i]);
            if((U16(Inode(ino),0)&0xf000)==0xa000){
                string target=new UTF8Encoding(false,true).GetString(Data(ino));
                if(target.StartsWith("/data/",StringComparison.Ordinal))target=target.Substring(6);
                else if(target.StartsWith("/",StringComparison.Ordinal))throw new IOException("An app path links outside data.vmdk.");
                else target=String.Join("/",prefix.ToArray())+"/"+target;
                for(int j=i+1;j<parts.Count;j++)target+="/"+parts[j];return ExportResolve(target,depth+1);
            }
            prefix.Add(parts[i]);
        }
        return ino;
    }
    void ExportExtents(byte[] tree,System.Collections.Generic.List<ExportExtent> spans,int depth,ExportState state){
        ExportCheck(state.Stop);
        if(depth<0||U16(tree,0)!=0xf30a)throw new IOException("Invalid app-file extent tree.");
        int count=U16(tree,2),level=U16(tree,6);
        if(12+count*12>tree.Length||level>5)throw new IOException("Invalid app-file extent count.");
        for(int i=0;i<count;i++){
            int p=12+i*12;
            if(level>0){ExportExtents(Block(U32(tree,p+4)+(long)U16(tree,p+8)*4294967296L),spans,depth-1,state);continue;}
            int encoded=U16(tree,p+4);if(encoded==0)throw new IOException("An app-file extent has no blocks.");
            bool empty=encoded>32768;long length=empty?encoded-32768:encoded;
            spans.Add(new ExportExtent{Logical=U32(tree,p),Physical=U32(tree,p+8)+(long)U16(tree,p+6)*4294967296L,Count=length,Empty=empty});
            if(spans.Count>1000000)throw new IOException("The app-file extent count exceeds the export limit.");
        }
    }
    void ExportFile(uint number,byte[] inode,long size,ExportState state){
        var spans=new System.Collections.Generic.List<ExportExtent>();
        bool extents=(U32(inode,32)&0x80000)!=0;
        if(extents){byte[] tree=new byte[60];Buffer.BlockCopy(inode,40,tree,0,60);ExportExtents(tree,spans,5,state);spans.Sort((a,b)=>a.Logical.CompareTo(b.Logical));}
        int span=0;byte[] zeros=new byte[blockSize];long per=blockSize/4;
        for(long logical=0,offset=0;offset<size;logical++,offset+=blockSize){
            ExportCheck(state.Stop);long physical=0;
            if(extents){while(span<spans.Count&&spans[span].Logical+spans[span].Count<=logical)span++;if(span<spans.Count&&spans[span].Logical<=logical&&!spans[span].Empty)physical=spans[span].Physical+(logical-spans[span].Logical);}
            else{
                long n=logical;
                if(n<12)physical=U32(inode,40+(int)n*4);
                else if((n-=12)<per)physical=Indirect(U32(inode,88),n,1);
                else if((n-=per)<per*per)physical=Indirect(U32(inode,92),n,2);
                else physical=Indirect(U32(inode,96),n-per*per,3);
            }
            byte[] bytes=physical==0?zeros:Block(physical);state.Output.Write(bytes,0,(int)Math.Min(blockSize,size-offset));
        }
    }
    static void ExportOctal(byte[] header,int offset,int length,long number){
        if(number<0)throw new IOException("Negative file metadata cannot be exported.");
        string value=Convert.ToString(number,8);
        if(value.Length>=length)throw new IOException("App-file metadata exceeds the supported TAR format.");
        byte[] bytes=Encoding.ASCII.GetBytes(value.PadLeft(length-1,'0')+"\0");Buffer.BlockCopy(bytes,0,header,offset,length);
    }
    static void ExportText(byte[] header,int offset,int length,string value){byte[] bytes=Encoding.UTF8.GetBytes(value);Buffer.BlockCopy(bytes,0,header,offset,Math.Min(length,bytes.Length));}
    static void ExportHeader(Stream output,string name,string link,char type,long size,int mode,long uid,long gid,long modified){
        byte[] header=new byte[512];ExportText(header,0,100,name);ExportOctal(header,100,8,mode&0xfff);ExportOctal(header,108,8,uid);ExportOctal(header,116,8,gid);ExportOctal(header,124,12,size);ExportOctal(header,136,12,modified);
        for(int i=148;i<156;i++)header[i]=32;header[156]=(byte)type;ExportText(header,157,100,link);ExportText(header,257,6,"ustar\0");ExportText(header,263,2,"00");
        long sum=0;foreach(byte value in header)sum+=value;ExportText(header,148,8,Convert.ToString(sum,8).PadLeft(6,'0')+"\0 ");output.Write(header,0,512);
    }
    static void ExportPadding(Stream output,long size){int count=(int)((512-size%512)%512);if(count>0)output.Write(new byte[count],0,count);}
    static void ExportLong(Stream output,string value,char type){byte[] bytes=Encoding.UTF8.GetBytes(value+"\0");ExportHeader(output,"././@LongLink","",type,bytes.Length,420,0,0,0);output.Write(bytes,0,bytes.Length);ExportPadding(output,bytes.Length);}
    static bool ExportProtected(string name){
        string value=name.ToLowerInvariant();
        if(value=="workspace"||value=="workspaces"||value=="scripts"||value=="autoexec"||value=="autoexecute")return true;
        if(value=="cookies"||value.StartsWith("cookies-",StringComparison.Ordinal)||value.EndsWith(".db",StringComparison.Ordinal)||value.EndsWith(".db-wal",StringComparison.Ordinal)||value.EndsWith(".db-shm",StringComparison.Ordinal))return true;
        return (value.EndsWith(".json",StringComparison.Ordinal)||value.EndsWith(".xml",StringComparison.Ordinal))&&(value.Contains("preference")||value.Contains("prefs")||value.Contains("settings"));
    }
    static bool ExportDisposable(string path,string package){
        string relative=null;
        foreach(string root in new[]{"data/","user/0/","user_de/0/","media/0/Android/data/","media/0/Android/media/"}){
            string prefix=root+package+"/";if(path.StartsWith(prefix,StringComparison.Ordinal)){relative=path.Substring(prefix.Length);break;}
        }
        if(relative==null)return false;
        foreach(string prefix in new[]{"cache","code_cache","lib","app_webview/Default/Cache","app_webview/Default/Code Cache","app_webview/Default/GPUCache","app_webview/GPUCache","app_webview/ShaderCache","app_webview/GrShaderCache","files/ota_rbxm_decompressed_cache","files/UniversalApp_cache","files/appData/OTAPatchBackups","files/appData/logs"}){
            if(relative.Equals(prefix,StringComparison.Ordinal)||relative.StartsWith(prefix+"/",StringComparison.Ordinal))return true;
        }
        return false;
    }
    void ExportTree(uint number,string path,int depth,ExportState state,bool disposable,bool protect){
        ExportCheck(state.Stop);if(depth>128||path.Length>32768)throw new IOException("App data exceeds supported directory depth.");
        byte[] inode=Inode(number);int fullMode=U16(inode,0),kind=fullMode&0xf000;
        string leaf=path.Substring(path.LastIndexOf('/')+1);
        protect=protect||ExportProtected(leaf);
        disposable=!protect&&(disposable||ExportDisposable(path,state.Package));
        if(disposable&&kind!=0x4000)return;
        if((U32(inode,32)&0x10000000)!=0)throw new IOException("Encrypted app files cannot be exported offline.");
        long uid=U16(inode,2)+(inode.Length>=122?(long)U16(inode,120)*65536:0),gid=U16(inode,24)+(inode.Length>=124?(long)U16(inode,122)*65536:0);
        long size=U32(inode,4)+(kind==0x8000?(long)U32(inode,108)*4294967296L:0),modified=U32(inode,16);
        if(kind!=0x4000&&kind!=0x8000&&kind!=0xa000)throw new IOException("An app directory contains a special file that cannot be exported safely.");
        string name=kind==0x4000?path+"/":path,link=kind==0xa000?new UTF8Encoding(false,true).GetString(Data(number)):"";
        if(Encoding.UTF8.GetByteCount(name)>100)ExportLong(state.Output,name,'L');if(Encoding.UTF8.GetByteCount(link)>100)ExportLong(state.Output,link,'K');
        ExportHeader(state.Output,name,link,kind==0x4000?'5':kind==0xa000?'2':'0',kind==0x8000?size:0,fullMode,uid,gid,modified);
        if(kind==0x8000){ExportFile(number,inode,size,state);ExportPadding(state.Output,size);state.Files++;state.Bytes+=size;}
        else if(kind==0xa000){state.Links++;}
        else{
            state.Directories++;if(!state.Active.Add(number))throw new IOException("A repeated app directory prevented a complete export.");
            foreach(var child in ExportChildren(number))ExportTree(child.Inode,path+"/"+child.Name,depth+1,state,disposable,protect);
            state.Active.Remove(number);
        }
    }
    public LauncherAppExportResult ExportApp(string package,string archive,string stop){
        if(!System.Text.RegularExpressions.Regex.IsMatch(package,@"^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$"))throw new ArgumentException("Invalid app package name.");
        ExportCheck(stop);uint privateRoot;
        string privatePath="data/"+package;
        try{privateRoot=ExportResolve(privatePath,0);}catch(FileNotFoundException){privatePath="user/0/"+package;privateRoot=ExportResolve(privatePath,0);}
        if((U16(Inode(privateRoot),0)&0xf000)!=0x4000)throw new IOException("The app private-data directory is missing.");
        var state=new ExportState{Stop=stop,Package=package};var roots=new System.Collections.Generic.List<string>{privatePath};
        foreach(string root in new[]{"user_de/0/","media/0/Android/data/","media/0/Android/media/"}){
            string path=root+package;try{uint ino=ExportResolve(path,0);if((U16(Inode(ino),0)&0xf000)==0x4000)roots.Add(path);else throw new IOException("An app-data root is not a directory.");}catch(FileNotFoundException){}
        }
        using(var output=new FileStream(archive,FileMode.CreateNew,FileAccess.Write,FileShare.Read,1048576,FileOptions.SequentialScan)){
            state.Output=output;ExportTree(privateRoot,privatePath,0,state,false,false);
            for(int i=1;i<roots.Count;i++)ExportTree(ExportResolve(roots[i],0),roots[i],0,state,false,false);
            output.Write(new byte[1024],0,1024);output.Flush(true);
        }
        string hash;
        using(var sha=SHA256.Create())using(var input=File.OpenRead(archive)){
            byte[] buffer=new byte[1048576];int count;
            while((count=input.Read(buffer,0,buffer.Length))>0){ExportCheck(stop);sha.TransformBlock(buffer,0,count,buffer,0);}
            sha.TransformFinalBlock(new byte[0],0,0);hash=BitConverter.ToString(sha.Hash).Replace("-","");
        }
        ExportCheck(stop);
        return new LauncherAppExportResult{Package=package,Archive=archive,Sha256=hash,Files=state.Files,Directories=state.Directories,Links=state.Links,Bytes=state.Bytes,ArchiveBytes=new FileInfo(archive).Length};
    }
}

public sealed class LauncherImportEntry {
    public string Path,Content,Hash,Link;public char Type;public long Size,Uid,Gid,Modified;public int Mode;
}
public sealed partial class LauncherOfflineDisk {
    [DllImport("kernel32.dll",SetLastError=true)]static extern bool DeviceIoControl(Microsoft.Win32.SafeHandles.SafeFileHandle file,uint code,byte[] input,int inputSize,byte[] output,int outputSize,out int returned,IntPtr overlapped);
    long PartitionLength(){byte[] sb=Read(fsBase+1024,1024);long blocks=U32(sb,4);if((U32(sb,96)&128)!=0)blocks+=(long)U32(sb,336)*4294967296L;long length=checked(blocks*blockSize);if(length<=0||length>capacity-fsBase)throw new IOException("Invalid data-partition length.");return length;}
    static long[] RecoveryState(byte[] sb){if(sb.Length!=1024||U16(sb,56)!=0xef53)throw new IOException("Unsupported filesystem recovery metadata.");return new[]{(long)U16(sb,58),(long)U32(sb,96),(long)U32(sb,232),(long)U32(sb,100)};}
    public long[] FilesystemRecoveryState(){return RecoveryState(Read(fsBase+1024,1024));}
    public static long[] EditablePartitionRecoveryState(string path){using(var input=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.Read)){input.Position=1024;byte[] sb=new byte[1024];int done=0;while(done<sb.Length){int n=input.Read(sb,done,sb.Length-done);if(n==0)throw new EndOfStreamException("Incomplete filesystem recovery metadata.");done+=n;}return RecoveryState(sb);}}
    uint GrainSector(long number){long gdi=number/entries;byte[] table;if(!tables.TryGetValue(gdi,out table)){uint sector=U32(Physical(directory+gdi*4,4),0);table=sector==0?new byte[entries*4]:Physical((long)sector*512,entries*4);if(tables.Count>=256)tables.Clear();tables[gdi]=table;}return U32(table,(int)(number%entries)*4);}
    public void CreateEditablePartition(string output,string stop){
        long length=PartitionLength();int returned;
        using(var target=new FileStream(output,FileMode.CreateNew,FileAccess.ReadWrite,FileShare.None)){
            if(!DeviceIoControl(target.SafeFileHandle,0x900c4,null,0,null,0,out returned,IntPtr.Zero))throw new IOException("Offline import needs a local disk that supports sparse files (NTFS).");
            target.SetLength(length);
            for(long pos=fsBase;pos<fsBase+length;){ExportCheck(stop);long number=pos/grain;int count=(int)Math.Min(grain-pos%grain,fsBase+length-pos);uint sector=GrainSector(number);
                if(sector>1){byte[] data=Physical((long)sector*512+pos%grain,count);bool nonzero=false;foreach(byte b in data)if(b!=0){nonzero=true;break;}if(nonzero){target.Position=pos-fsBase;target.Write(data,0,data.Length);}}
                pos+=count;
            }target.Flush(true);
        }
    }
    void Put(long offset,byte[] bytes){file.Position=offset;file.Write(bytes,0,bytes.Length);}
    uint Allocate(byte[] data){long at=checked((file.Length+511)/512*512);if(at/512>UInt32.MaxValue)throw new IOException("VMDK allocation exceeds supported range.");file.SetLength(at+data.Length);Put(at,data);return (uint)(at/512);}
    long EnsureGrainTable(long root,long index){uint sector=U32(Physical(root+index*4,4),0);if(sector==0){sector=Allocate(new byte[entries*4]);Put(root+index*4,BitConverter.GetBytes(sector));}return (long)sector*512;}
    void PutGrain(long number,byte[] data){
        uint sector=GrainSector(number);long index=number/entries,entry=(number%entries)*4;
        if(sector<=1){sector=Allocate(data);long primary=EnsureGrainTable(directory,index);Put(primary+entry,BitConverter.GetBytes(sector));
            long redundant=U64(Physical(48,8),0)*512;if(redundant>0){long second=EnsureGrainTable(redundant,index);Put(second+entry,BitConverter.GetBytes(sector));}tables.Remove(index);
        }else Put((long)sector*512,data);
    }
    public static void ApplyEditablePartition(string disk,string partition,string stop){
        using(var target=new LauncherOfflineDisk(disk,true))using(var input=new FileStream(partition,FileMode.Open,FileAccess.Read,FileShare.Read)){
            long length=target.PartitionLength();if(input.Length!=length)throw new IOException("Edited partition length changed.");long start=0,last=-1;byte[] output=new byte[16*4096];
            while(start<length){ExportCheck(stop);byte[] request=new byte[16];Buffer.BlockCopy(BitConverter.GetBytes(start),0,request,0,8);Buffer.BlockCopy(BitConverter.GetBytes(length-start),0,request,8,8);int returned;
                bool ok=DeviceIoControl(input.SafeFileHandle,0x940cf,request,16,output,output.Length,out returned,IntPtr.Zero);int error=Marshal.GetLastWin32Error();if(!ok&&error!=234)throw new IOException("Cannot enumerate sparse import data: "+error);
                if(returned%16!=0)throw new IOException("Invalid sparse-file range list.");if(returned==0)break;
                long next=start;
                for(int p=0;p<returned;p+=16){long offset=BitConverter.ToInt64(output,p),count=BitConverter.ToInt64(output,p+8);if(offset<start||count<=0||offset>length-count)throw new IOException("Invalid sparse-file range.");next=offset+count;
                    for(long number=(target.fsBase+offset)/target.grain;number<=(target.fsBase+offset+count-1)/target.grain;number++){
                        if(number==last)continue;last=number;ExportCheck(stop);long virtualStart=number*target.grain,low=Math.Max(virtualStart,target.fsBase),high=Math.Min(virtualStart+target.grain,target.fsBase+length);
                        byte[] before=target.Read(virtualStart,(int)Math.Min(target.grain,target.capacity-virtualStart)),after=(byte[])before.Clone();input.Position=low-target.fsBase;int wanted=(int)(high-low),done=0;
                        while(done<wanted){int n=input.Read(after,(int)(low-virtualStart)+done,wanted-done);if(n==0)throw new EndOfStreamException();done+=n;}
                        bool changed=false;for(int i=0;i<before.Length;i++)if(before[i]!=after[i]){changed=true;break;}if(changed)target.PutGrain(number,after);
                    }
                }if(next<=start)throw new IOException("Sparse-file range query did not advance.");start=next;if(ok)break;
            }target.file.Flush(true);
        }
    }
    public string[] ImportRemovalList(string package){
        var result=new List<string>();foreach(string root in new[]{"data/"+package,"user_de/0/"+package,"media/0/Android/data/"+package,"media/0/Android/obb/"+package,"media/0/Android/media/"+package}){
            try{uint number=ExportResolve(root,0);ImportRemoval(number,root,result,new HashSet<uint>(),0);}catch(FileNotFoundException){}
        }return result.ToArray();
    }
    void ImportRemoval(uint number,string path,List<string> result,HashSet<uint> active,int depth){
        if(depth>128)throw new IOException("Template app data is too deeply nested.");int kind=U16(Inode(number),0)&0xf000;
        if(kind==0x4000){if(!active.Add(number))throw new IOException("Template app data contains a directory cycle.");foreach(var child in ExportChildren(number))ImportRemoval(child.Inode,path+"/"+child.Name,result,active,depth+1);active.Remove(number);}
        result.Add((kind==0x4000?"rmdir ":"rm ")+LauncherImportArchive.Quote("/"+path));
    }
    public long[] ImportOwners(string package){byte[] node=Inode(ExportResolve("data/"+package,0));if((U16(node,0)&0xf000)!=0x4000)throw new IOException("Initialize both apps in LDPlayer 0 once before importing.");return new[]{(long)U16(node,2)+(long)U16(node,120)*65536,(long)U16(node,24)+(long)U16(node,122)*65536};}
    public bool ImportPathExists(string path){try{ExportResolve(path,0);return true;}catch(FileNotFoundException){return false;}}
    public void VerifyImported(LauncherImportEntry[] entries,string package,long uid,long gid,string stop){
        long sourceUid=-1,sourceGid=-1;foreach(var e in entries)if(e.Path=="data/"+package){sourceUid=e.Uid;sourceGid=e.Gid;}
        foreach(var e in entries){ExportCheck(stop);uint number=ExportResolveWithoutFinalLink(e.Path);byte[] inode=Inode(number);int kind=U16(inode,0)&0xf000;int expected=e.Type=='5'?0x4000:e.Type=='2'?0xa000:0x8000;
            if(kind!=expected||(U16(inode,0)&0xfff)!=(e.Mode&0xfff))throw new IOException("Imported entry type/permissions differ: "+e.Path);
            long actualUid=U16(inode,2)+(long)U16(inode,120)*65536,actualGid=U16(inode,24)+(long)U16(inode,122)*65536;
            if(actualUid!=(e.Uid==sourceUid?uid:e.Uid)||actualGid!=(e.Gid==sourceGid?gid:e.Gid))throw new IOException("Imported ownership differs: "+e.Path);
            if(e.Type=='2'){if(new UTF8Encoding(false,true).GetString(Data(number))!=e.Link)throw new IOException("Imported symbolic link differs.");}
            else if(e.Type=='0')using(var sha=SHA256.Create())using(var sink=new ImportHashStream(sha)){long size=U32(inode,4)+(long)U32(inode,108)*4294967296L;if(size!=e.Size)throw new IOException("Imported file length differs: "+e.Path);ExportFile(number,inode,size,new ExportState{Output=sink,Stop=stop});sha.TransformFinalBlock(new byte[0],0,0);if(BitConverter.ToString(sha.Hash).Replace("-","")!=e.Hash)throw new IOException("Imported file content differs: "+e.Path);}
        }
    }
    uint ExportResolveWithoutFinalLink(string path){int slash=path.LastIndexOf('/');return Child(ExportResolve(path.Substring(0,slash),0),path.Substring(slash+1));}
    sealed class ImportHashStream:Stream{readonly HashAlgorithm hash;public ImportHashStream(HashAlgorithm h){hash=h;}public override void Write(byte[] b,int o,int n){hash.TransformBlock(b,o,n,b,o);}public override bool CanRead{get{return false;}}public override bool CanSeek{get{return false;}}public override bool CanWrite{get{return true;}}public override long Length{get{throw new NotSupportedException();}}public override long Position{get{throw new NotSupportedException();}set{throw new NotSupportedException();}}public override void Flush(){}public override int Read(byte[] b,int o,int n){throw new NotSupportedException();}public override long Seek(long o,SeekOrigin s){throw new NotSupportedException();}public override void SetLength(long n){throw new NotSupportedException();}}
}
public static class LauncherImportArchive {
    public static string Quote(string value){if(value.IndexOfAny(new[]{'\0','\r','\n','"','\\'})>=0)throw new IOException("An import path contains unsupported control or quoting characters.");return "\""+value+"\"";}
    static string Text(byte[] b,int p,int n){return new UTF8Encoding(false,true).GetString(b,p,n).TrimEnd('\0');}
    static long Octal(byte[] b,int p,int n){string value=Encoding.ASCII.GetString(b,p,n).Trim('\0',' ');return value.Length==0?0:Convert.ToInt64(value,8);}
    static void Exact(Stream s,byte[] b,int count){int done=0;while(done<count){int n=s.Read(b,done,count-done);if(n==0)throw new EndOfStreamException("The app-data archive is incomplete.");done+=n;}}
    static string Normalize(string path,string package){
        path=path.TrimEnd('/');Quote(path);if(path.StartsWith("/",StringComparison.Ordinal)||path.Length>32768)throw new IOException("Unsafe archive path.");foreach(string part in path.Split('/'))if(part==""||part=="."||part=="..")throw new IOException("Unsafe archive path.");
        foreach(string root in new[]{"data/","user/0/","user_de/0/","media/0/Android/data/","media/0/Android/media/","media/0/Android/obb/"}){string allowed=root+package;if(path==allowed||path.StartsWith(allowed+"/",StringComparison.Ordinal)){if(root=="user/0/")return "data/"+package+path.Substring(allowed.Length);return path;}}
        throw new IOException("Archive contains a path outside the selected app: "+path);
    }
    public static LauncherImportEntry[] Prepare(string archive,string package,string destination,string stop){
        if(!System.Text.RegularExpressions.Regex.IsMatch(package,@"^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$"))throw new IOException("Invalid import package name.");
        var result=new List<LauncherImportEntry>();var paths=new Dictionary<string,char>(StringComparer.Ordinal);string longName=null,longLink=null;bool end=false;
        using(var input=File.OpenRead(archive)){
            byte[] header=new byte[512],buffer=new byte[1048576];
            while(input.Position<input.Length){if(File.Exists(stop))throw new OperationCanceledException("Import cancelled.");Exact(input,header,512);bool zero=true;foreach(byte value in header)if(value!=0){zero=false;break;}if(zero){end=true;break;}
                long checksum=0;for(int i=0;i<512;i++)checksum+=(i>=148&&i<156)?32:header[i];if(checksum!=Octal(header,148,8))throw new IOException("Archive header checksum differs.");
                long size=Octal(header,124,12);if(size<0||size>input.Length-input.Position)throw new IOException("Invalid archive file size.");char type=(char)header[156];
                if(type=='L'||type=='K'){if(size>131072)throw new IOException("Archive name is too long.");byte[] name=new byte[(int)size];Exact(input,name,name.Length);string value=new UTF8Encoding(false,true).GetString(name).TrimEnd('\0');if(type=='L')longName=value;else longLink=value;}
                else{
                    if(type=='\0')type='0';if(type!='0'&&type!='2'&&type!='5')throw new IOException("Unsupported archive entry type.");if(type!='0'&&size!=0)throw new IOException("Invalid directory/link archive size.");
                    string name=longName??Text(header,0,100);if(longName==null){string prefix=Text(header,345,155);if(prefix.Length>0)name=prefix+"/"+name;}name=Normalize(name,package);string link=longLink??Text(header,157,100);longName=null;longLink=null;if(type=='2')Quote(link);
                    if(paths.ContainsKey(name))throw new IOException("Repeated archive entry.");paths.Add(name,type);
                    var e=new LauncherImportEntry{Path=name,Type=type,Size=size,Link=link,Mode=(int)Octal(header,100,8),Uid=Octal(header,108,8),Gid=Octal(header,116,8),Modified=Octal(header,136,12)};
                    if(type=='0'){
                        e.Content=System.IO.Path.Combine(destination,result.Count.ToString("D8")+".bin");using(var output=new FileStream(e.Content,FileMode.CreateNew,FileAccess.Write,FileShare.None))using(var sha=SHA256.Create()){
                            for(long left=size;left>0;){if(File.Exists(stop))throw new OperationCanceledException("Import cancelled.");int count=(int)Math.Min(left,buffer.Length);Exact(input,buffer,count);output.Write(buffer,0,count);sha.TransformBlock(buffer,0,count,buffer,0);left-=count;}sha.TransformFinalBlock(new byte[0],0,0);e.Hash=BitConverter.ToString(sha.Hash).Replace("-","");output.Flush(true);
                        }
                    }result.Add(e);if(result.Count>1000000)throw new IOException("Archive has too many entries.");
                }
                long padding=(512-size%512)%512;if(input.Position>input.Length-padding)throw new IOException("Archive padding is incomplete.");input.Position+=padding;
            }
        }
        if(!end||longName!=null||longLink!=null||!paths.ContainsKey("data/"+package)||paths["data/"+package]!='5')throw new IOException("Archive has no complete app-data root.");
        foreach(var e in result){string parent=e.Path;while(parent.LastIndexOf('/')>0){parent=parent.Substring(0,parent.LastIndexOf('/'));char kind;if(paths.TryGetValue(parent,out kind)&&kind!='5')throw new IOException("Archive places files beneath a non-directory.");}}
        return result.ToArray();
    }
}

public sealed partial class LauncherOfflineDisk {
    public long[] SessionFileMetadata(string path){
        byte[] node=Inode(ExportResolve(path,0));
        if((U16(node,0)&0xf000)!=0x8000)throw new System.IO.IOException("Session file is not a regular file.");
        return new[]{(long)(U16(node,0)&0xfff),(long)U16(node,2)+(long)U16(node,120)*65536,(long)U16(node,24)+(long)U16(node,122)*65536,(long)U32(node,16)};
    }
}

public static class LauncherSessionFiles {
    [DllImport("winsqlite3.dll",CallingConvention=CallingConvention.Cdecl,EntryPoint="sqlite3_open_v2")]static extern int Open(byte[] path,out IntPtr db,int flags,IntPtr vfs);
    [DllImport("winsqlite3.dll",CallingConvention=CallingConvention.Cdecl,EntryPoint="sqlite3_close")]static extern int Close(IntPtr db);
    [DllImport("winsqlite3.dll",CallingConvention=CallingConvention.Cdecl,EntryPoint="sqlite3_backup_init")]static extern IntPtr Start(IntPtr dst,byte[] dn,IntPtr src,byte[] sn);
    [DllImport("winsqlite3.dll",CallingConvention=CallingConvention.Cdecl,EntryPoint="sqlite3_backup_step")]static extern int Step(IntPtr backup,int pages);
    [DllImport("winsqlite3.dll",CallingConvention=CallingConvention.Cdecl,EntryPoint="sqlite3_backup_finish")]static extern int Finish(IntPtr backup);
    [DllImport("winsqlite3.dll",CallingConvention=CallingConvention.Cdecl,EntryPoint="sqlite3_exec")]static extern int Exec(IntPtr db,byte[] sql,IntPtr callback,IntPtr state,out IntPtr error);
    [DllImport("winsqlite3.dll",CallingConvention=CallingConvention.Cdecl,EntryPoint="sqlite3_free")]static extern void Free(IntPtr error);
    static byte[] Utf8(string s){return Encoding.UTF8.GetBytes(s+"\0");}
    public static string ConsolidateCookies(byte[] database,byte[] wal,byte[] journal,string output){
        string stage=Path.Combine(Path.GetDirectoryName(output),".c-"+Guid.NewGuid().ToString("N").Substring(0,12));Directory.CreateDirectory(stage);
        IntPtr src=IntPtr.Zero,dst=IntPtr.Zero,backup=IntPtr.Zero;string temp=output+".tmp-"+Guid.NewGuid().ToString("N").Substring(0,12);
        try{
            string input=Path.Combine(stage,"Cookies");File.WriteAllBytes(input,database);if(wal!=null&&wal.Length>0)File.WriteAllBytes(input+"-wal",wal);if(journal!=null&&journal.Length>0)File.WriteAllBytes(input+"-journal",journal);
            if(Open(Utf8(input),out src,2,IntPtr.Zero)!=0)throw new IOException("Saved cookie database could not be opened.");
            if(Open(Utf8(temp),out dst,6,IntPtr.Zero)!=0)throw new IOException("Cookie backup could not be created.");
            backup=Start(dst,Utf8("main"),src,Utf8("main"));if(backup==IntPtr.Zero)throw new IOException("Cookie backup could not start.");
            if(Step(backup,-1)!=101)throw new IOException("Cookie backup did not finish.");int rc=Finish(backup);backup=IntPtr.Zero;if(rc!=0)throw new IOException("Cookie backup did not close cleanly.");
            IntPtr error;rc=Exec(dst,Utf8("PRAGMA journal_mode=DELETE;"),IntPtr.Zero,IntPtr.Zero,out error);if(error!=IntPtr.Zero)Free(error);if(rc!=0)throw new IOException("Cookie backup could not be made standalone.");
            if(Close(dst)!=0)throw new IOException("Cookie backup is still in use.");dst=IntPtr.Zero;Close(src);src=IntPtr.Zero;
            string value=LauncherOfflineSession.Read(temp);if(String.IsNullOrEmpty(value))throw new IOException("The saved cookie database has no .ROBLOSECURITY value.");
            using(var stream=new FileStream(temp,FileMode.Open,FileAccess.ReadWrite,FileShare.None))stream.Flush(true);
            if(File.Exists(output))File.Replace(temp,output,null);else File.Move(temp,output);return value;
        }finally{if(backup!=IntPtr.Zero)Finish(backup);if(dst!=IntPtr.Zero)Close(dst);if(src!=IntPtr.Zero)Close(src);if(File.Exists(temp))File.Delete(temp);Directory.Delete(stage,true);}
    }
    public static string Hash(byte[] bytes){using(var sha=SHA256.Create())return BitConverter.ToString(sha.ComputeHash(bytes)).Replace("-","");}
    static void Field(byte[] h,int offset,int count,string value){byte[] b=Encoding.UTF8.GetBytes(value);if(b.Length>count)throw new IOException("TAR field is too long.");Buffer.BlockCopy(b,0,h,offset,b.Length);}
    static void Octal(byte[] h,int offset,int count,long value){Field(h,offset,count,Convert.ToString(value,8).PadLeft(count-1,'0')+"\0");}
    static void Header(Stream output,string path,long size,bool directory){byte[] h=new byte[512];string name=path,prefix="";if(Encoding.UTF8.GetByteCount(name)>100){int slash=name.LastIndexOf('/');while(slash>0){string a=name.Substring(0,slash),b=name.Substring(slash+1);if(b.Length>0&&Encoding.UTF8.GetByteCount(a)<=155&&Encoding.UTF8.GetByteCount(b)<=100){prefix=a;name=b;break;}slash=name.LastIndexOf('/',slash-1);}if(prefix.Length==0)throw new IOException("Session TAR path is too long.");}Field(h,0,100,name);Field(h,345,155,prefix);Octal(h,100,8,directory?448:384);Octal(h,108,8,10000);Octal(h,116,8,10000);Octal(h,124,12,size);Octal(h,136,12,DateTimeOffset.UtcNow.ToUnixTimeSeconds());for(int i=148;i<156;i++)h[i]=32;h[156]=(byte)(directory?'5':'0');Field(h,257,6,"ustar\0");Field(h,263,2,"00");int sum=0;foreach(byte b in h)sum+=b;Field(h,148,8,Convert.ToString(sum,8).PadLeft(6,'0')+"\0 ");output.Write(h,0,h.Length);}
    public static int ExportTar(string directory,string package,string archive){
        return ExportTar(directory,package,archive,new[]{"app_webview/Default/Cookies","shared_prefs/prefs.xml","files/appData/LocalStorage/appStorage.json"},new[]{"Cookies","prefs.xml","appStorage.json"},new string[0]);
    }
    public static int ExportTar(string directory,string package,string archive,string[] relative,string[] names,string[] directories){
        if(relative.Length!=names.Length)throw new IOException("Session export file mapping is incomplete.");
        string root="data/"+package;var dirs=new HashSet<string>(StringComparer.Ordinal);dirs.Add(root);
        foreach(string p in relative){string at=root+"/"+p;while(at.LastIndexOf('/')>root.Length){at=at.Substring(0,at.LastIndexOf('/'));dirs.Add(at);}}
        foreach(string p in directories){string at=root+"/"+p;while(at.Length>root.Length){dirs.Add(at);at=at.Substring(0,at.LastIndexOf('/'));}}
        var ordered=new List<string>(dirs);ordered.Sort(delegate(string a,string b){int d=a.Split('/').Length.CompareTo(b.Split('/').Length);return d==0?String.CompareOrdinal(a,b):d;});
        using(var output=new FileStream(archive,FileMode.CreateNew,FileAccess.Write,FileShare.None)){
            foreach(string p in ordered)Header(output,p,0,true);
            for(int i=0;i<names.Length;i++){byte[] b=File.ReadAllBytes(Path.Combine(directory,names[i]));Header(output,root+"/"+relative[i],b.Length,false);output.Write(b,0,b.Length);int pad=(512-b.Length%512)%512;output.Write(new byte[pad],0,pad);}output.Write(new byte[1024],0,1024);output.Flush(true);
        }return dirs.Count;
    }
}

public sealed class LauncherSessionTreeEntry {
 public string Path,Kind,Link;public long Length,Uid,Gid;public int Mode;
}
public sealed partial class LauncherOfflineDisk {
 public LauncherSessionTreeEntry TargetedFileMetadata(string path){
  uint number=ExportResolveWithoutFinalLink(path);byte[] inode=Inode(number);int kind=U16(inode,0)&0xf000;
  if(kind!=0x8000)throw new IOException("Targeted identity/session path is not a regular file: /"+path);
  return new LauncherSessionTreeEntry{Path=path,Kind="File",Length=U32(inode,4)+(long)U32(inode,108)*4294967296L,Mode=U16(inode,0)&0xfff,Uid=U16(inode,2)+(long)U16(inode,120)*65536,Gid=U16(inode,24)+(long)U16(inode,122)*65536};
 }
 public LauncherSessionTreeEntry[] SessionTree(string package){return SessionTree(package,null);}
 public long[] SessionRootOwners(string root){byte[] node=Inode(ExportResolve(root,0));if((U16(node,0)&0xf000)!=0x4000)throw new IOException("App-data root is not a directory: /"+root);return new[]{(long)U16(node,2)+(long)U16(node,120)*65536,(long)U16(node,24)+(long)U16(node,122)*65536,(long)(U16(node,0)&0xfff)};}
 public LauncherSessionTreeEntry[] SessionRootTree(string package,string root){
  if(!System.Text.RegularExpressions.Regex.IsMatch(package,@"^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$")||(root!="data/"+package&&root!="user_de/0/"+package))throw new IOException("Invalid renewal app-data root.");
  uint number=ExportResolve(root,0);var output=new List<LauncherSessionTreeEntry>();SessionTreeWalk(number,"",0,output,new HashSet<uint>(),root,null);return output.ToArray();
 }
 public LauncherSessionTreeEntry[] SessionTree(string package,string excludedPathPattern){
  if(!System.Text.RegularExpressions.Regex.IsMatch(package,@"^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$"))throw new IOException("Invalid app package.");
  string root="data/"+package;uint number;try{number=ExportResolve(root,0);}catch(IOException e){throw new IOException("Cannot open app-data directory /"+root+": "+e.Message,e);}
  var excluded=String.IsNullOrEmpty(excludedPathPattern)?null:new System.Text.RegularExpressions.Regex(excludedPathPattern,System.Text.RegularExpressions.RegexOptions.CultureInvariant);
  var output=new List<LauncherSessionTreeEntry>();SessionTreeWalk(number,"",0,output,new HashSet<uint>(),root,excluded);return output.ToArray();
 }
 void SessionTreeWalk(uint number,string path,int depth,List<LauncherSessionTreeEntry> output,HashSet<uint> active,string root,System.Text.RegularExpressions.Regex excluded){
  if(path.Length>0&&excluded!=null&&excluded.IsMatch(path))return;
  string full="/"+root+(path.Length>0?"/"+path:"");
  if(depth>64||output.Count>=500000)throw new IOException("App-data tree exceeds backup limits at "+full+".");
  byte[] inode;try{inode=Inode(number);}catch(IOException e){throw new IOException("Cannot read app-data entry "+full+" (inode "+number+"): "+e.Message,e);}
  int kind=U16(inode,0)&0xf000;
  if(path.Length>0){
   if(kind!=0x8000&&kind!=0x4000&&kind!=0xa000&&kind!=0xc000&&kind!=0x1000)throw new IOException("Unsupported app-data entry type at "+full+" (inode "+number+", type 0x"+kind.ToString("X4")+", mode 0x"+U16(inode,0).ToString("X4")+").");
   output.Add(new LauncherSessionTreeEntry{Path=path,Kind=kind==0x4000?"Directory":kind==0xa000?"Link":kind==0xc000?"Socket":kind==0x1000?"Fifo":"File",Length=U32(inode,4)+(kind==0x8000?(long)U32(inode,108)*4294967296L:0),Mode=U16(inode,0)&0xfff,Uid=U16(inode,2)+(long)U16(inode,120)*65536,Gid=U16(inode,24)+(long)U16(inode,122)*65536,Link=kind==0xa000?new UTF8Encoding(false,true).GetString(Data(number)):null});
  }
  if(kind!=0x4000)return;if(!active.Add(number))throw new IOException("App-data tree contains a directory cycle at "+full+" (inode "+number+").");
  List<ExportEntry> children;try{children=ExportChildren(number);}catch(IOException e){throw new IOException("Cannot read app-data directory "+full+" (inode "+number+"): "+e.Message,e);}
  foreach(var child in children)SessionTreeWalk(child.Inode,path.Length==0?child.Name:path+"/"+child.Name,depth+1,output,active,root,excluded);active.Remove(number);
 }
 public string SaveSessionTreeFile(string path,string target,string stop){
  ExportCheck(stop);uint number=ExportResolveWithoutFinalLink(path);byte[] inode=Inode(number);if((U16(inode,0)&0xf000)!=0x8000)throw new IOException("Backup source is not a regular file.");
  long size=U32(inode,4)+(long)U32(inode,108)*4294967296L;
  using(var sha=SHA256.Create())using(var output=new FileStream(target,FileMode.CreateNew,FileAccess.Write,FileShare.None)){
   using(var crypto=new CryptoStream(output,sha,CryptoStreamMode.Write)){
    ExportFile(number,inode,size,new ExportState{Output=crypto,Stop=stop});crypto.FlushFinalBlock();
    if(output.Length!=size)throw new IOException("Incomplete app-data backup file.");output.Flush(true);return BitConverter.ToString(sha.Hash).Replace("-","");
   }
  }
 }
}
public static class LauncherSessionTreeArchive {
 static void Field(byte[] h,int offset,int count,string value){byte[] b=Encoding.UTF8.GetBytes(value);if(b.Length>count)throw new IOException("TAR path field is too long.");Buffer.BlockCopy(b,0,h,offset,b.Length);}
 static void Octal(byte[] h,int offset,int count,long value){if(value<0)throw new IOException("Negative TAR metadata.");Field(h,offset,count,Convert.ToString(value,8).PadLeft(count-1,'0')+"\0");}
 static void Header(Stream output,string path,char type,long size,int mode,string link){
  byte[] h=new byte[512];string name=path,prefix="";if(Encoding.UTF8.GetByteCount(name)>100){int slash=name.LastIndexOf('/');while(slash>0){string a=name.Substring(0,slash),b=name.Substring(slash+1);if(Encoding.UTF8.GetByteCount(a)<=155&&Encoding.UTF8.GetByteCount(b)<=100){prefix=a;name=b;break;}slash=name.LastIndexOf('/',slash-1);}if(prefix.Length==0){Long(output,path,'L');name="long-app-data-path";}}
  if(!String.IsNullOrEmpty(link)&&Encoding.UTF8.GetByteCount(link)>100){Long(output,link,'K');link="long-app-data-link";}
  Field(h,0,100,name);Field(h,345,155,prefix);Octal(h,100,8,mode);Octal(h,108,8,10000);Octal(h,116,8,10000);Octal(h,124,12,size);Octal(h,136,12,DateTimeOffset.UtcNow.ToUnixTimeSeconds());for(int i=148;i<156;i++)h[i]=32;h[156]=(byte)type;if(!String.IsNullOrEmpty(link))Field(h,157,100,link);Field(h,257,6,"ustar\0");Field(h,263,2,"00");int sum=0;foreach(byte b in h)sum+=b;Field(h,148,8,Convert.ToString(sum,8).PadLeft(6,'0')+"\0 ");output.Write(h,0,h.Length);
 }
 static void Long(Stream output,string value,char type){byte[] b=Encoding.UTF8.GetBytes(value+"\0");Header(output,"././@LongLink",type,b.Length,420,"");output.Write(b,0,b.Length);int padding=(512-b.Length%512)%512;if(padding>0)output.Write(new byte[padding],0,padding);}
 public static int Export(string appFolder,string package,string archive,LauncherImportEntry[] entries,string stop){
  string root="data/"+package;var dirs=new HashSet<string>(StringComparer.Ordinal);dirs.Add(root);var explicitDirs=new Dictionary<string,int>(StringComparer.Ordinal);
  foreach(var e in entries){string path=root+"/"+e.Path;if(e.Type=='5'){dirs.Add(path);explicitDirs[path]=e.Mode;}int slash=path.LastIndexOf('/');while(slash>root.Length){path=path.Substring(0,slash);dirs.Add(path);slash=path.LastIndexOf('/');}}
  var ordered=new List<string>(dirs);ordered.Sort(delegate(string a,string b){int d=a.Split('/').Length.CompareTo(b.Split('/').Length);return d==0?String.CompareOrdinal(a,b):d;});
  using(var output=new FileStream(archive,FileMode.CreateNew,FileAccess.Write,FileShare.None)){
   foreach(string dir in ordered){int mode;Header(output,dir+"/",'5',0,explicitDirs.TryGetValue(dir,out mode)?mode:448,"");}
   byte[] buffer=new byte[1048576];foreach(var e in entries){if(!String.IsNullOrEmpty(stop)&&File.Exists(stop))throw new OperationCanceledException("App-data export stopped.");if(e.Type=='5')continue;Header(output,root+"/"+e.Path,e.Type,e.Type=='0'?e.Size:0,e.Mode,e.Link);
    if(e.Type=='0'){using(var input=new FileStream(Path.Combine(appFolder,e.Content),FileMode.Open,FileAccess.Read,FileShare.Read)){if(input.Length!=e.Size)throw new IOException("Backup changed during export.");int n;while((n=input.Read(buffer,0,buffer.Length))>0){if(!String.IsNullOrEmpty(stop)&&File.Exists(stop))throw new OperationCanceledException("App-data export stopped.");output.Write(buffer,0,n);}}int padding=(int)((512-e.Size%512)%512);if(padding>0)output.Write(new byte[padding],0,padding);}
   }output.Write(new byte[1024],0,1024);output.Flush(true);
  }return dirs.Count;
 }
}

public sealed class LauncherStrictAssetResult {
 public string Path,Format,Sha256;public long Bytes,DecodedBytes;public int DecodedObjects,DatabaseRows,DatabaseCells;
 public bool ExactCookie,ExactCookieUtf16,ExactCookieBase64,ExactCookieHex,ExactUserId;
 public System.Collections.Generic.Dictionary<string,int> Labels=new System.Collections.Generic.Dictionary<string,int>();
 public System.Collections.Generic.Dictionary<string,int> ValueFields=new System.Collections.Generic.Dictionary<string,int>();
 public System.Collections.Generic.List<string> Containers=new System.Collections.Generic.List<string>(),Limitations=new System.Collections.Generic.List<string>(),DatabaseTables=new System.Collections.Generic.List<string>();
}
public sealed class LauncherStrictAssetPolicy {
 static readonly string[] fieldNames={".roblosecurity","roblosecurity","refreshtoken","refresh_token","accesstoken","access_token","authtoken","auth_token","accountblob","set-cookie"};
 readonly System.Collections.Generic.List<int[]> fieldNext=new System.Collections.Generic.List<int[]>();
 readonly System.Collections.Generic.List<System.Collections.Generic.List<int>> fieldEnds=new System.Collections.Generic.List<System.Collections.Generic.List<int>>();
 public LauncherStrictAssetPolicy(){
  fieldNext.Add(new int[256]);fieldEnds.Add(new System.Collections.Generic.List<int>());
  for(int p=0;p<fieldNames.Length;p++){int state=0;foreach(char ch in fieldNames[p]){if(fieldNext[state][ch]==0){fieldNext[state][ch]=fieldNext.Count;fieldNext.Add(new int[256]);fieldEnds.Add(new System.Collections.Generic.List<int>());}state=fieldNext[state][ch];}fieldEnds[state].Add(p);}
  int[] fail=new int[fieldNext.Count];var queue=new System.Collections.Generic.Queue<int>();for(int ch=0;ch<256;ch++)if(fieldNext[0][ch]!=0)queue.Enqueue(fieldNext[0][ch]);
  while(queue.Count>0){int state=queue.Dequeue();for(int ch=0;ch<256;ch++){int next=fieldNext[state][ch];if(next==0){fieldNext[state][ch]=fieldNext[fail[state]][ch];continue;}fail[next]=fieldNext[fail[state]][ch];fieldEnds[next].AddRange(fieldEnds[fail[next]]);queue.Enqueue(next);}}
 }
 void ScanFields(string text,LauncherStrictAssetResult result){
  int state=0;for(int i=0;i<text.Length;i++){int ch=text[i];if(ch>=65&&ch<=90)ch+=32;state=ch<256?fieldNext[state][ch]:0;if(fieldEnds[state].Count==0)continue;
   foreach(int field in fieldEnds[state]){int at=i+1;if(at<text.Length&&(text[at]=='\"'||text[at]=='\''))at++;while(at<text.Length&&System.Char.IsWhiteSpace(text[at]))at++;if(at>=text.Length||(text[at]!=':'&&text[at]!='='))continue;at++;while(at<text.Length&&System.Char.IsWhiteSpace(text[at]))at++;if(at<text.Length&&(text[at]=='\"'||text[at]=='\''))at++;
    int start=at;while(at<text.Length&&at-start<4096){char value=text[at];if(value<=32||value=='\"'||value=='\''||value=='<'||value=='>'||value==';'||value==','||value=='}'||value=='{')break;at++;}
    if(at-start>=8){string value=text.Substring(start,at-start);if(!value.StartsWith("function",System.StringComparison.OrdinalIgnoreCase)&&!value.StartsWith("return",System.StringComparison.OrdinalIgnoreCase))Add(result.ValueFields,fieldNames[field]);}
   }
  }
 }
 readonly System.Text.RegularExpressions.Regex labels=new System.Text.RegularExpressions.Regex(@"(?i)\.ROBLOSECURITY|roblosecurity|authenticationticket|authticket|refreshtoken|refresh_token|accesstoken|access_token|id_token|authtoken|auth_token|accountblob|set-cookie|csrf-token|x-csrf-token|sessionid|session_id|userid|username|loggedin|isloggedin|login|authentication|session",System.Text.RegularExpressions.RegexOptions.Compiled,System.TimeSpan.FromSeconds(2));
 readonly System.Text.Encoding single=System.Text.Encoding.GetEncoding(28591);
 readonly System.Collections.Generic.HashSet<string> visited=new System.Collections.Generic.HashSet<string>();
 readonly System.Collections.Generic.Dictionary<string,bool> decisions=new System.Collections.Generic.Dictionary<string,bool>(System.StringComparer.OrdinalIgnoreCase);
 readonly System.Collections.Generic.Dictionary<string,byte[]> decoded=new System.Collections.Generic.Dictionary<string,byte[]>();long cachedDecodedBytes;
 string cookie,cookieB64,cookieHex,userId;long decodedBudget;string zstdTool;
 public void Configure(string session,string id,string zstd){cookie=session;cookieB64=System.Convert.ToBase64String(System.Text.Encoding.UTF8.GetBytes(session));cookieHex=System.BitConverter.ToString(System.Text.Encoding.UTF8.GetBytes(session)).Replace("-","");userId=id;zstdTool=zstd;decisions.Clear();decoded.Clear();cachedDecodedBytes=0;}
 byte[] Decode(byte[] bytes,string format){string key=Hash(bytes);byte[] found;if(decoded.TryGetValue(key,out found))return found;byte[] result=format=="Zstandard"?Zstd(bytes):Inflate(bytes,format=="gzip");if(cachedDecodedBytes+result.LongLength<=67108864){decoded[key]=result;cachedDecodedBytes+=result.LongLength;}return result;}
 void Add(System.Collections.Generic.Dictionary<string,int> d,string k){k=k.ToLowerInvariant();int n;d.TryGetValue(k,out n);d[k]=n+1;}
 string Hash(byte[] b){using(var s=System.Security.Cryptography.SHA256.Create())return System.BitConverter.ToString(s.ComputeHash(b)).Replace("-","");}
 bool Has(byte[] b,int at,string s){if(at<0||b.Length-at<s.Length)return false;for(int i=0;i<s.Length;i++)if(b[at+i]!=(byte)s[i])return false;return true;}
 public string Format(byte[] b){
  if(Has(b,0,"RBXH"))return "RBXH cache wrapper";
  if(Has(b,0,"SQLite format 3"))return "SQLite database";
  if(b.Length>=4&&((b[0]==0x37&&b[1]==0x7f&&b[2]==6&&(b[3]==0x82||b[3]==0x83))))return "SQLite WAL";
  if(Has(b,0,"<roblox!"))return "Roblox binary model";if(Has(b,0,"<roblox")||Has(b,0,"<?xml"))return "XML/text";
  if(b.Length>3&&b[0]==0x1f&&b[1]==0x8b)return "gzip";
  if(b.Length>3&&b[0]==0x28&&b[1]==0xb5&&b[2]==0x2f&&b[3]==0xfd)return "Zstandard";
  if(Has(b,0,"PK\x03\x04"))return "ZIP";
  if(b.Length>6&&(b[0]&15)==8&&(((int)b[0]*256+b[1])%31)==0)return "zlib";
  if(b.Length>8&&Has(b,0,"\x89PNG"))return "PNG";if(b.Length>3&&b[0]==255&&b[1]==216)return "JPEG";
  if(Has(b,0,"RIFF"))return "RIFF media";if(Has(b,0,"OggS"))return "Ogg media";if(Has(b,0,"DDS "))return "DDS texture";
  if(b.Length==0)return "Empty";
  int text=0;for(int i=0;i<System.Math.Min(4096,b.Length);i++)if(b[i]==9||b[i]==10||b[i]==13||(b[i]>=32&&b[i]<127))text++;
  return text>=System.Math.Min(4096,b.Length)*0.9?"Text/JSON/source":"Other binary/container";
 }
 byte[] ReadStream(System.IO.Stream input,int limit){using(var output=new System.IO.MemoryStream()){var buffer=new byte[65536];int n;while((n=input.Read(buffer,0,buffer.Length))>0){if(output.Length+n>limit)throw new System.IO.IOException("Decoded object exceeds the 256 MiB audit bound.");output.Write(buffer,0,n);}return output.ToArray();}}
 byte[] Inflate(byte[] b,bool gzip){using(var input=new System.IO.MemoryStream(b,gzip?0:2,gzip?b.Length:b.Length-6)){using(System.IO.Stream zip=gzip?(System.IO.Stream)new System.IO.Compression.GZipStream(input,System.IO.Compression.CompressionMode.Decompress):new System.IO.Compression.DeflateStream(input,System.IO.Compression.CompressionMode.Decompress)){return ReadStream(zip,268435456);}}}
 byte[] Zstd(byte[] b){
  var start=new System.Diagnostics.ProcessStartInfo(zstdTool,"-d -q -c");start.UseShellExecute=false;start.CreateNoWindow=true;start.RedirectStandardInput=true;start.RedirectStandardOutput=true;start.RedirectStandardError=true;
  using(var p=System.Diagnostics.Process.Start(start)){
   var writer=System.Threading.Tasks.Task.Run(delegate{p.StandardInput.BaseStream.Write(b,0,b.Length);p.StandardInput.Close();});
   var reader=System.Threading.Tasks.Task.Run(delegate{return ReadStream(p.StandardOutput.BaseStream,268435456);});var err=p.StandardError.ReadToEndAsync();
   if(!p.WaitForExit(30000)){p.Kill();throw new System.IO.IOException("Zstandard decode timed out.");}writer.GetAwaiter().GetResult();byte[] result=reader.GetAwaiter().GetResult();err.GetAwaiter().GetResult();if(p.ExitCode!=0)throw new System.IO.IOException("Zstandard decode did not complete.");return result;
  }
 }
 byte[] Lz4(byte[] src,int offset,int count,int length){
  if(length<0||length>268435456)throw new System.IO.IOException("Roblox chunk exceeds audit decode bound.");byte[] dst=new byte[length];int end=offset+count,pos=offset,outpos=0;
  while(pos<end){int token=src[pos++],literal=token>>4;if(literal==15){int more;do{if(pos>=end)throw new System.IO.IOException("Truncated LZ4 literals.");more=src[pos++];literal=checked(literal+more);}while(more==255);}
   if(pos+literal>end||outpos+literal>length)throw new System.IO.IOException("Invalid LZ4 literal size.");System.Buffer.BlockCopy(src,pos,dst,outpos,literal);pos+=literal;outpos+=literal;if(pos==end)break;
   if(pos+2>end)throw new System.IO.IOException("Truncated LZ4 match.");int distance=src[pos]|src[pos+1]<<8;pos+=2;if(distance==0||distance>outpos)throw new System.IO.IOException("Invalid LZ4 match offset.");int match=(token&15)+4;if((token&15)==15){int more;do{if(pos>=end)throw new System.IO.IOException("Truncated LZ4 match length.");more=src[pos++];match=checked(match+more);}while(more==255);}
   if(outpos+match>length)throw new System.IO.IOException("Invalid LZ4 match size.");for(int i=0;i<match;i++){dst[outpos]=dst[outpos-distance];outpos++;}
  }if(outpos!=length)throw new System.IO.IOException("LZ4 decoded size mismatch.");return dst;
 }
 void ScanBytes(byte[] b,LauncherStrictAssetResult result,int depth,string location){
  if(depth>6){result.Limitations.Add(location+": nested depth exceeds six.");return;}
  if(depth>0){decodedBudget+=b.Length;if(decodedBudget>1073741824){result.Limitations.Add(location+": decoded total exceeds 1 GiB/file.");return;}result.DecodedObjects++;result.DecodedBytes+=b.Length;}
  string text=single.GetString(b);
  if(!System.String.IsNullOrEmpty(cookie)){result.ExactCookie|=text.Contains(cookie);result.ExactCookieBase64|=text.Contains(cookieB64);result.ExactCookieHex|=text.IndexOf(cookieHex,System.StringComparison.OrdinalIgnoreCase)>=0;result.ExactCookieUtf16|=text.Contains(single.GetString(System.Text.Encoding.Unicode.GetBytes(cookie)));}
  if(!System.String.IsNullOrEmpty(userId))result.ExactUserId|=text.Contains(userId);
  
  ScanFields(text,result);
  string format=Format(b);
  try{
   if(format=="RBXH cache wrapper"){
    if(b.Length<37||System.BitConverter.ToInt32(b,4)!=2)throw new System.IO.IOException("Unrecognized RBXH wrapper geometry.");
    long url=System.BitConverter.ToUInt32(b,8);if(url>b.Length-37)throw new System.IO.IOException("Unrecognized RBXH URL bounds.");
    long headers=System.BitConverter.ToUInt32(b,(int)(17+url)),payload=System.BitConverter.ToUInt32(b,(int)(25+url)),offset=37+url+headers;
    if(offset>b.Length||payload!=b.Length-offset)throw new System.IO.IOException("Unrecognized RBXH payload bounds.");
    byte[] output=new byte[(int)payload];System.Buffer.BlockCopy(b,(int)offset,output,0,output.Length);result.Containers.Add(location+": RBXH v2 cache payload");ScanBytes(output,result,depth+1,location+"/cache-payload");
   }else if(format=="gzip"||format=="zlib"||format=="Zstandard"){
    string key=Hash(b);if(!visited.Add(key))return;result.Containers.Add(location+": "+format);byte[] output=Decode(b,format);ScanBytes(output,result,depth+1,location+"/decoded");
   }else if(format=="ZIP"){
    result.Containers.Add(location+": ZIP");using(var mem=new System.IO.MemoryStream(b))using(var zip=new System.IO.Compression.ZipArchive(mem,System.IO.Compression.ZipArchiveMode.Read)){
     int index=0;foreach(var entry in zip.Entries){if(entry.FullName.EndsWith("/"))continue;using(var stream=entry.Open()){ScanBytes(ReadStream(stream,268435456),result,depth+1,location+"/ZIP-entry-"+(index++));}}
    }
   }else if(format=="Roblox binary model"){
    int at=32,index=0;while(at+16<=b.Length){string tag=System.Text.Encoding.ASCII.GetString(b,at,4);int compressed=System.BitConverter.ToInt32(b,at+4),plain=System.BitConverter.ToInt32(b,at+8);at+=16;
     if(compressed<0||plain<0||at+(long)(compressed>0?compressed:plain)>b.Length)throw new System.IO.IOException("Invalid Roblox chunk bounds.");int n=compressed>0?compressed:plain;byte[] output;
     if(compressed>0){if(n>=4&&b[at]==0x28&&b[at+1]==0xb5&&b[at+2]==0x2f&&b[at+3]==0xfd){byte[] packed=new byte[n];System.Buffer.BlockCopy(b,at,packed,0,n);output=Zstd(packed);}else output=Lz4(b,at,n,plain);}else{output=new byte[n];System.Buffer.BlockCopy(b,at,output,0,n);}
     result.Containers.Add(location+": Roblox chunk "+index+" "+tag.TrimEnd('\0')+(compressed>0?" compressed":" uncompressed"));ScanBytes(output,result,depth+1,location+"/chunk-"+index);index++;at+=n;if(tag=="END\0")break;
    }
   }else if(format=="Other binary/container"){
    int found=0;for(int at=1;at<System.Math.Min(b.Length-4,4096)&&found<16;at++){
     bool zstd=b[at]==0x28&&b[at+1]==0xb5&&b[at+2]==0x2f&&b[at+3]==0xfd,gzip=b[at]==0x1f&&b[at+1]==0x8b&&b[at+2]==8;
     if(!zstd&&!gzip)continue;byte[] packed=new byte[b.Length-at];System.Buffer.BlockCopy(b,at,packed,0,packed.Length);
     try{byte[] output=zstd?Zstd(packed):Inflate(packed,true);result.Containers.Add(location+": embedded "+(zstd?"Zstandard":"gzip")+" at "+at);ScanBytes(output,result,depth+1,location+"/embedded-"+at);found++;}catch(System.Exception){result.Limitations.Add(location+": embedded compressed signature at "+at+" could not be decoded.");}
    }
   }
  }catch(System.Exception e){result.Limitations.Add(location+": "+e.GetType().Name+" while decoding "+format+".");}
 }
 public LauncherStrictAssetResult Scan(string file,string path){
  byte[] b=System.IO.File.ReadAllBytes(file);var result=new LauncherStrictAssetResult{Path=path,Bytes=b.LongLength,Format=Format(b),Sha256=Hash(b)};decodedBudget=0;visited.Clear();ScanBytes(b,result,0,"file");return result;
 }
 public bool IsAsset(string path,string file){return IsAsset(path,file,null);}
 public bool IsAsset(string path,string file,string knownHash){
  if(!Candidate(path))return false;
  try{
   var info=new System.IO.FileInfo(file);if(info.Length==0||info.Length>268435456)return false;
   bool decision;if(!System.String.IsNullOrEmpty(knownHash)&&decisions.TryGetValue(knownHash,out decision))return decision;
   byte[] bytes=System.IO.File.ReadAllBytes(file);string hash=System.String.IsNullOrEmpty(knownHash)?Hash(bytes):knownHash;decodedBudget=0;visited.Clear();decoded.Clear();cachedDecodedBytes=0;
   decision=false;if(Proof(bytes,0)){var scan=new LauncherStrictAssetResult{Path=path,Bytes=bytes.LongLength,Format=Format(bytes),Sha256=hash};ScanBytes(bytes,scan,0,"file");decision=scan.Limitations.Count==0&&!scan.ExactCookie&&!scan.ExactCookieUtf16&&!scan.ExactCookieBase64&&!scan.ExactCookieHex&&scan.ValueFields.Count==0;}
   if(decisions.Count<20000)decisions[hash]=decision;return decision;
  }catch(System.Exception){return false;}finally{decoded.Clear();cachedDecodedBytes=0;}
 }
 public bool Candidate(string path){return System.Text.RegularExpressions.Regex.IsMatch(path,@"^(?:cache/rbx-storage(?:/|$)|files/(?:ota_rbxm_decompressed_cache(?:/|$)|UniversalApp_cache(?:_checksum)?$)|files/appData/(?:OTAPatchBackups(?:/|$)|rbx-storage\.(?:db(?:-(?:wal|shm|journal))?|id)$))",System.Text.RegularExpressions.RegexOptions.CultureInvariant);}
 bool Proof(byte[] b,int depth){
  if(depth>3)return false;string format=Format(b);
  if(format=="RBXH cache wrapper"){
   if(b.Length<37||System.BitConverter.ToInt32(b,4)!=2)return false;
   long url=System.BitConverter.ToUInt32(b,8);if(url>b.Length-37)return false;
   long headers=System.BitConverter.ToUInt32(b,(int)(17+url)),size=System.BitConverter.ToUInt32(b,(int)(25+url)),offset=37+url+headers;
   if(offset>b.Length||size!=b.Length-offset)return false;byte[] payload=new byte[(int)size];System.Buffer.BlockCopy(b,(int)offset,payload,0,payload.Length);return Proof(payload,depth+1);
  }
  if(format=="gzip"||format=="zlib"||format=="Zstandard")return Proof(Decode(b,format),depth+1);
  if(format=="Roblox binary model"){
   if(b.Length<48)return false;int at=32,chunks=0;
   while(at+16<=b.Length){string tag=System.Text.Encoding.ASCII.GetString(b,at,4);int packed=System.BitConverter.ToInt32(b,at+4),plain=System.BitConverter.ToInt32(b,at+8);if(packed<0||plain<0)return false;at+=16;int size=packed>0?packed:plain;if((long)at+size>b.Length)return false;at+=size;chunks++;if(tag=="END\0")return at==b.Length&&chunks>=2;}
   return false;
  }
  if(format=="PNG"||format=="JPEG")using(var stream=new System.IO.MemoryStream(b,false))using(var image=System.Drawing.Image.FromStream(stream,false,true))return image.Width>0&&image.Height>0;
  return false;
 }

}

'@
}}finally{[Threading.Monitor]::Exit($gate)}}
function Show-LauncherResetTemplateWarning {
    param([string]$Message)
    [Windows.Forms.MessageBox]::Show($Ui.Form,$Message,'Reset blocked: LDPlayer 0 files missing',[Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
}

function Read-OfflineBackupAccounts {
    param([string]$DataPath,[string[]]$Packages,[string]$TemporaryRoot)
    Initialize-OfflineDiskNative
    $disk=[LauncherOfflineDisk]::new($DataPath)
    $accounts=@{}
    $stage=Join-Path $TemporaryRoot ('.r-'+[guid]::NewGuid().ToString('N').Substring(0,12))
    Assert-LauncherManagedPath $stage $TemporaryRoot
    $null=[IO.Directory]::CreateDirectory($stage)
    Protect-DiskBackupDirectory $stage
    try{
        $accounts.PackageIssues=@(Get-OfflineBackupPackageIssues $disk $Packages)
        foreach($package in $Packages){
            if($package -notmatch '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$'){throw 'Invalid offline app package.'}
            $profile=@{userId=$null;username='';displayName=''};$cookie='';$problem=''
            try{
                $prefix='data/'+$package
                $xml=$null
                foreach($filename in @('prefs.xml','pref.xml')){
                    $bytes=$disk.TryRead($prefix+'/shared_prefs/'+$filename)
                    if($null -ne $bytes){$xml=[Text.UTF8Encoding]::new($false,$true).GetString($bytes);break}
                }
                $profile=ConvertFrom-AppDataAccountPreferences $xml
                $bytes=$disk.TryRead($prefix+'/app_webview/Default/Cookies')
                if($null -ne $bytes){
                    $appStage=Join-Path $stage ([string][Array]::IndexOf($Packages,$package));$null=[IO.Directory]::CreateDirectory($appStage)
                    $database=Join-Path $appStage 'Cookies';[IO.File]::WriteAllBytes($database,$bytes)
                    foreach($suffix in @('-wal','-journal')){
                        $journal=$disk.TryRead($prefix+'/app_webview/Default/Cookies'+$suffix)
                        if($null -ne $journal){[IO.File]::WriteAllBytes(($database+$suffix),$journal)}
                    }
                    $cookie=[LauncherOfflineSession]::Read($database)
                }
            }catch{$problem='Account files could not be read safely.'}
            $missing=New-Object 'System.Collections.Generic.List[string]'
            if(-not $cookie){$missing.Add('.ROBLOSECURITY')}
            foreach($field in @('userId','username','displayName')){if(-not $profile[$field]){$missing.Add($field)}}
            if($problem){$missing.Add($problem)}
            $accounts[$package]=@{Profile=$profile;Session=$cookie;Missing=$missing.ToArray()}
        }
        return $accounts
    }finally{
        $disk.Dispose()
        Assert-LauncherManagedPath $stage $TemporaryRoot
        foreach($item in @(Get-ChildItem -LiteralPath $stage -Force -Recurse)){Assert-LauncherManagedPath $item.FullName $TemporaryRoot}
        [IO.Directory]::Delete($stage,$true)
    }
}


function ConvertFrom-AppDataAccountPreferences {
    param([AllowNull()][string]$Text)
    $profile=@{userId=$null;username='';displayName=''}
    if(-not $Text){return $profile}
    $settings=[Xml.XmlReaderSettings]::new();$settings.DtdProcessing=[Xml.DtdProcessing]::Prohibit;$settings.XmlResolver=$null;$settings.MaxCharactersInDocument=4194304
    $input=[IO.StringReader]::new($Text);$reader=[Xml.XmlReader]::Create($input,$settings)
    try{
        $document=[Xml.XmlDocument]::new();$document.XmlResolver=$null;$document.Load($reader)
        if($document.DocumentElement.Name -cne 'map'){throw 'Unsupported preference document.'}
        foreach($pair in @(@('userid_long','userId'),@('username','username'),@('displayName','displayName'))){
            $nodes=$document.SelectNodes('/map/*[@name="'+$pair[0]+'"]')
            if($nodes.Count -gt 1){throw 'Ambiguous account metadata.'}
            if($nodes.Count){$node=$nodes[0];$value=if($node.HasAttribute('value')){$node.GetAttribute('value')}else{$node.InnerText};$profile[$pair[1]]=$value}
        }
        $id=0L
        if([long]::TryParse([string]$profile.userId,[ref]$id) -and $id -gt 0){$profile.userId=$id}else{$profile.userId=$null}
        foreach($key in @('username','displayName')){if($profile[$key].Length -gt 200 -or $profile[$key] -match '[\x00-\x1f\x7f]'){throw 'Unsupported account metadata.'}}
        return $profile
    }finally{$reader.Dispose();$input.Dispose()}
}






function Start-NoRootBaseEmulator {
    param($InstanceInfo=$null)
    Assert-PoolSetupTurn
    if($script:PendingInstanceRestoration){throw (New-PackageCheckRestartError)}
    if($script:PendingEmulatorRestore){Invoke-PendingEmulatorRestore;$InstanceInfo=$null}
    if($script:PackageCheckRestartPending){throw (New-PackageCheckRestartError)}
    $instance=$InstanceInfo
    if($null -eq $instance){$instance=Get-InstanceInfo -Id $InstanceIndex}
    if($null -eq $instance){throw "LDPlayer ID $InstanceIndex does not exist."}
    Enter-EmulatorLoadingSlot
    $script:RecoveryScope='Startup'
    if($instance.ProcessId -le 0 -or -not $instance.AndroidStarted){Set-EmulatorLiveObservation -EmulatorState Starting -ResetApps}
    if(-not $instance.AndroidStarted){$script:RequiredAppsCheckedKey=$null;$script:VpnVerifiedBoot=0;;$script:LoadedAppDataCaptures=@{};;$script:AppDataAdbSerial=$null;;;;}
    $limit=2;if($Config.InstanceOpenTimeoutLimit){$limit=$Config.InstanceOpenTimeoutLimit}
    while($true){
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped during emulator startup.')}
        if($instance.ProcessId -gt 0 -and $instance.AndroidStarted){
            Set-EmulatorLiveObservation -EmulatorState Running
            $script:CurrentEmulatorInstance=$instance;$script:AppDataBootIdentity=$instance.ProcessId

            $script:StartupFailureCount=0;$script:RecoveryScope='Packages'
            Confirm-EmulatorStartupAdb -BootIdentity $instance.ProcessId
            Request-EmulatorWindowLayout -BootIdentity $instance.ProcessId
            $null=Save-LoadedEmulatorAppData -BootIdentity $instance.ProcessId
            $script:StartupFailureCount=0
            return
        }
        $attempt=1+[int]$script:StartupFailureCount
        $startupError=$null
        try{
            if($instance.ProcessId -le 0){Invoke-SpacedEmulatorLaunch -Relaunch:([bool]$script:RecoveringEmulator)}
            $deadline=[datetime]::UtcNow.AddSeconds($Config.LdPlayerOpenTimeout)
            Write-FlowStatus "Waiting for Android (up to $($Config.LdPlayerOpenTimeout)s; attempt $attempt/$limit)..."
            while([datetime]::UtcNow -lt $deadline){
                if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped during emulator startup.')}
                $instance=Get-InstanceInfo -Id $InstanceIndex -TimeoutSeconds (Get-CommandBudget $deadline)
                if($null -ne $instance -and $instance.ProcessId -gt 0 -and $instance.AndroidStarted){break}
                Wait-FlowPause ([math]::Max(1,$Config.PollInterval))
            }
            if($null -ne $instance -and $instance.ProcessId -gt 0 -and $instance.AndroidStarted){continue}
            $startupError='Android startup timed out.'
        }catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch [OperationCanceledException]{throw}
        catch{$startupError=$_.Exception.Message}
        $script:StartupFailureCount=1+[int]$script:StartupFailureCount
        Write-FlowStatus "Startup failed ($($script:StartupFailureCount)/$limit): $startupError"
        if($script:StartupFailureCount -ge $limit){Set-EmulatorRestoreRequired -Reason "Emulator startup failed $limit times."}
        Write-FlowStatus 'Closing and reopening this emulator before the next startup attempt.'
        $null=Invoke-Ld -Arguments @('quit','--index',"$InstanceIndex")
        $script:RecoveringEmulator=$true;$script:CurrentEmulatorInstance=$null;$script:VpnVerifiedBoot=0
        Wait-FlowPause ([math]::Max(1,$Config.InstanceRelaunchDelay))
        $instance=Get-InstanceInfo -Id $InstanceIndex
        if($null -eq $instance){throw "LDPlayer ID $InstanceIndex is missing after closing."}
        
        if($instance.ProcessId -gt 0){throw 'The emulator has not finished closing. Startup will retry without opening apps.'}
    }
}
function Close-NoRootManagedInstance {
    $instance=Get-NoRootInstance
    if(-not $instance){throw 'The emulator inventory is unavailable while closing the maintenance pass.'}
    $script:NoRootClosingProcesses=@()
    foreach($processId in @($instance.ProcessId,$instance.UiProcessId,$instance.VmProcessId)|Where-Object{$_ -gt 0}|Sort-Object -Unique){
        $process=Get-Process -Id $processId -ErrorAction SilentlyContinue
        if($process){try{$script:NoRootClosingProcesses+=@(@{Id=$processId;StartTicks=$process.StartTime.ToUniversalTime().Ticks})}finally{$process.Dispose()}}
    }
    if($InstanceIndex -gt 0){
        foreach($process in @(Get-InstanceRestorationHostProcesses -Settings $Config -OldId $InstanceIndex)){
            if($script:NoRootClosingProcesses.Id -notcontains $process.ProcessId){$script:NoRootClosingProcesses+=@(@{Id=$process.ProcessId;StartTicks=$process.StartTicks})}
        }
    }
    if($instance.ProcessId -gt 0 -or $instance.AndroidStarted){
        $probe=Invoke-NoRootNative @('adb','--index',"$InstanceIndex",'--command','shell echo LAUNCHER_ADB_READY') 2 -IgnoreStop
        if($probe.Success -and $probe.Output -ceq 'LAUNCHER_ADB_READY'){
            $packages=@(@($Config.GamePackages)+@('com.privateinternetaccess.android')|Where-Object{$_ -match '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$'}|Select-Object -Unique)
            $command='shell for p in '+($packages -join ' ')+'; do am force-stop $p; done; sync'
            $null=Invoke-NoRootNative @('adb','--index',"$InstanceIndex",'--command',$command) 5 -IgnoreStop
        }
        $closed=Invoke-NoRootNative @('quit','--index',"$InstanceIndex") 10 -IgnoreStop
        if(-not $closed.Success){throw 'LDPlayer did not accept the close command. Root settings were kept until it closes.'}
    }
    $deadline=[datetime]::UtcNow.AddSeconds([math]::Max(10,$Config.LdPlayerOpenTimeout))
    do{
        $instance=Get-NoRootInstance
        $alive=@($script:NoRootClosingProcesses|Where-Object{Test-RestoreProcessAlive $_.Id $_.StartTicks})
        if($instance -and $instance.ProcessId -le 0 -and -not $instance.AndroidStarted -and -not $alive.Count){
            $script:NoRootAdbCheckedBoot=0;$script:NoRootReadyBoot=0
            $script:RequiredAppsCheckedKey=$null;$script:CurrentEmulatorInstance=$null;$script:AppDataAdbSerial=$null
            $script:HybridForceJoinAfterRecovery=$true
            return
        }
        Start-Sleep -Milliseconds 250
    }while([datetime]::UtcNow -lt $deadline)
    throw 'The emulator or one of its processes is still running. Root settings were not changed while it was open.'
}
function Set-NoRootRootMode {
    param([bool]$Enabled)
    if($Enabled){throw 'This version does not enable Android root.'}
    $instance=Get-NoRootInstance
    if(-not $instance -or $instance.ProcessId -gt 0 -or $instance.AndroidStarted){throw 'Root settings can only change after this emulator is confirmed closed.'}
    foreach($previous in @($script:NoRootClosingProcesses)){
        if(Test-RestoreProcessAlive $previous.Id $previous.StartTicks){throw 'An emulator process is still exiting. Its root setting was not changed.'}
    }
    $path=Get-NoRootConfigPath
    $settings=ConvertFrom-Json ([IO.File]::ReadAllText($path))
    $settings|Add-Member NoteProperty 'basicSettings.rootMode' $Enabled -Force
    $settings|Add-Member NoteProperty 'basicSettings.autoRun' $false -Force
    Write-ReplacementTextFile -Path $path -Text ($settings|ConvertTo-Json -Depth 30) -Parent ([IO.Path]::GetDirectoryName($path))
    if((Get-NoRootRootMode) -ne $Enabled){throw 'The root setting was not saved correctly.'}
    Write-FlowStatus ('Root is now '+$(if($Enabled){'ON for app-data maintenance only.'}else{'OFF.'}))
}
function Confirm-NoRootAdb {
    param([int]$BootIdentity,[ValidateRange(1,15)][int]$Seconds=15)
    if($BootIdentity -gt 0 -and $script:NoRootAdbCheckedBoot -eq $BootIdentity){return}
    Assert-PoolSetupTurn
    Write-FlowStatus "Checking ADB (up to ${Seconds}s)..."
    $watch=[Diagnostics.Stopwatch]::StartNew()
    while($watch.Elapsed.TotalSeconds -lt $Seconds){
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped during ADB readiness verification.')}
        $remaining=$Seconds-$watch.Elapsed.TotalSeconds
        $result=Invoke-NoRootNative @('adb','--index',"$InstanceIndex",'--command','shell echo LAUNCHER_ADB_READY') ([math]::Min(3,$remaining))
        if($result.Success -and $result.Output -ceq 'LAUNCHER_ADB_READY'){
            $script:NoRootAdbCheckedBoot=$BootIdentity
            Write-FlowStatus 'ADB ready.'
            return
        }
        $remaining=$Seconds-$watch.Elapsed.TotalSeconds
        if($remaining -gt 0){Start-Sleep -Milliseconds ([int][math]::Min((Get-UniversalAdbInterval)*1000,$remaining*1000))}
    }
    Request-InstanceRestoration "ADB did not respond within $Seconds seconds after Android loaded." -AdbConnection
}

function Request-InstanceRestoration {
    param([string]$Reason,[switch]$AdbConnection)
    if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before queuing instance restoration.')}
    if($Config.LauncherVpnOnly){
        Assert-PoolSetupTurn
        Assert-LauncherVpnOnlyInstanceRestorationSafe
        $script:PendingInstanceRestoration=$false;$script:PendingRecoveryKind=$null;$script:PendingEmulatorRestore=$null
        $script:PiaRecoveryPending=$true;$script:VpnConnectionFailureCount=0
        Write-FlowStatus ($Reason+' VPN-only mode will restart the emulator and retry; no instance restoration is queued.') -Key RecoveryReason -Emulator
        Close-NoRootManagedInstance
        $script:NoRootReadyBoot=0;$script:NoRootAdbCheckedBoot=0;$script:VpnVerifiedBoot=0
        $failure=[OperationCanceledException]::new($Reason);$failure.Data['PoolNeedsSetup']=$true;throw $failure
    }
    if($script:PoolRole -ceq 'Monitor'){Request-LauncherMonitorCleanup -Package $Config.GamePackage -Emulator -Reason ('Instance restoration queued: '+$Reason)}
    Write-LauncherInstanceRestorationRequest $Config $InstanceIndex $Reason
    $script:PendingInstanceRestoration=$true;$script:PendingRecoveryKind='Data';$script:PendingRecoveryReason=$Reason;$script:PackageCheckRestartPending=$false
    Write-FlowStatus ($Reason+' Instance restoration queued.') -Key RecoveryReason -Emulator
    $failure=[OperationCanceledException]::new($Reason);$failure.Data['PoolNeedsSetup']=$true;$failure.Data['NoRootReplacementQueued']=$true;throw $failure
}
function Get-NoRootRootMode {
    param([int]$Id=$InstanceIndex)
    $settings=ConvertFrom-Json ([IO.File]::ReadAllText((Get-NoRootConfigPath $Id)))
    return ($settings.'basicSettings.rootMode' -eq $true)
}
function Invoke-NoRootNative {
    param([string[]]$Arguments,[double]$TimeoutSeconds=3,[switch]$IgnoreStop)
    $info=New-Object Diagnostics.ProcessStartInfo
    $info.FileName=$Config.LdConsolePath
    $info.Arguments=($Arguments|ForEach-Object{ConvertTo-NativeArgument $_}) -join ' '
    $info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
    $process=New-Object Diagnostics.Process;$process.StartInfo=$info;$adbLease=$null
    try{
        $adbLease=Enter-LauncherAdbInterval -Arguments $Arguments -IgnoreStop:$IgnoreStop
        $watch=[Diagnostics.Stopwatch]::StartNew()
        if(-not $process.Start()){return @{Success=$false;Output=''}}
        $stdout=$process.StandardOutput.ReadToEndAsync();$stderr=$process.StandardError.ReadToEndAsync()
        while(-not $process.WaitForExit(50)){
            if(-not $IgnoreStop -and (Test-FlowStopRequested)){throw [OperationCanceledException]::new('Stopped during the ADB check.')}
            if($watch.Elapsed.TotalSeconds -ge $TimeoutSeconds){return @{Success=$false;Output=''}}
        }
        $remaining=[int][math]::Max(0,($TimeoutSeconds-$watch.Elapsed.TotalSeconds)*1000)
        if(-not [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($stdout,$stderr),$remaining)){return @{Success=$false;Output=''}}
        return @{Success=($process.ExitCode -eq 0 -and -not $stderr.Result.Trim());Output=$stdout.Result.Trim()}
    }finally{try{try{if(-not $process.HasExited){$process.Kill()}}catch{};$process.Dispose()}finally{if($adbLease){$adbLease.Dispose()}}}
}
function Get-NoRootInstance {
    $inventory=Get-BootInventory -Settings $Config
    if($inventory.ContainsKey([int]$InstanceIndex)){return $inventory[[int]$InstanceIndex]}
    return $null
}
function Get-NoRootConfigPath {
    param([int]$Id=$InstanceIndex)
    if($Id -lt 0){throw 'Invalid emulator ID for root settings.'}
    return (Join-Path $Config.LdPlayerInstallPath "vms\config\leidian$Id.config")
}

$ErrorActionPreference = 'Stop'

$UiDumpPath = '/sdcard/launcher-flow.xml'

function Get-LauncherPowerShellPath {
    
    
    $current=[Diagnostics.Process]::GetCurrentProcess()
    try{
        $runningPath=$current.MainModule.FileName
        if([IO.Path]::GetFileName($runningPath) -in @('powershell.exe','pwsh.exe') -and [IO.File]::Exists($runningPath)){return $runningPath}
    }catch{}finally{$current.Dispose()}
    if($env:LAUNCHER_FLOW_POWERSHELL_EXE -and
        [IO.Path]::GetFileName($env:LAUNCHER_FLOW_POWERSHELL_EXE) -in @('powershell.exe','pwsh.exe') -and
        (Test-Path -LiteralPath $env:LAUNCHER_FLOW_POWERSHELL_EXE -PathType Leaf)){
        return $env:LAUNCHER_FLOW_POWERSHELL_EXE
    }
    foreach($name in @('pwsh.exe','powershell.exe')){
        $path=Join-Path $PSHOME $name
        if(Test-Path -LiteralPath $path -PathType Leaf){return $path}
    }
    throw 'PowerShell runtime is unavailable. Open launcher.exe to install it automatically.'
}

function Start-LauncherProcess {
    param($Process,[string]$Label='Program')
    try{return $Process.Start()}
    catch{
        $cause=$_.Exception
        while($cause.InnerException){$cause=$cause.InnerException}
        $code=if($cause -is [ComponentModel.Win32Exception]){' Windows error '+$cause.NativeErrorCode+'.'}else{''}
        $message="Could not start $Label at '$($Process.StartInfo.FileName)'.$code $($cause.Message)"
        throw [InvalidOperationException]::new($message,$cause)
    }
}

function ConvertTo-LauncherConfigKey {
    param([string]$Name)
    if($Name -ieq 'VpnFailuresBeforeDataReplacement'){return 'VpnFailuresBeforeInstanceRestoration'}
    if($Name -ieq 'MaxReplacingInstances'){return 'MaxRestoringInstances'}
    if($Name -ieq 'EnableCloudflare'){return 'EnableVpnCheck'}
    if($Name -ieq 'MaxRestoringInstances'){return 'MaxRestoringInstances'}
    if($Name -match '^(?:Delta|Noka)(Package|OpenTimeout|RelaunchDelay)$'){return ('Launcher'+$Matches[1])}
    return $Name
}

function Read-FlowConfig {
    param([string]$Path)
    Update-LauncherConfigFormat $Path
    if (-not (Test-Path -LiteralPath $Path)) { throw "Config file not found: $Path" }
    $values = @{
        ExcludedLdPlayerIds = ''; LdPlayerInstallPath = 'C:\LDPlayer\LDPlayer9'; LdConsolePath = ''; LogSnapshotLdPlayerId = ''
        GamePackages = ''; GamePackage = 'local.deltalite.a'; LauncherPackage = ''; ServerLink = ''; EmulatorsPerServerLink = '5'
        LdPlayerOpenTimeout = '120'; LauncherOpenTimeout = '60'; GameJoinTimeout = '120'; GameHomeTimeout = '60'; AppStateRecoveryTimeout = '30'; GameReadyLogMarker = ''
        UniversalAdbInterval = '2'; CommandTimeout = '30'; PollInterval = '1'; MinCheckDelay = '1'; RetryDelay = '2'
        InstanceLaunchDelay = '5'; InstanceRelaunchDelay = '10'
        MaxLoadingInstances = '5'; InstancesPerRow = '10'; LoadingInstanceThreshold = '10'; MaxLoadingInstancesAboveThreshold = '3'
        MaxLoadingApps = '2'
        AutoRestartHours = '0'; SkipRepairNextStart = '0'
        InstanceOpenTimeoutLimit = '2'; GameOpenTimeoutLimit = '2'; AppCrashLimit = '2'; AppAttemptFailureLimit = '3'; EarlyDisconnectWindowSeconds = '300'; EarlyDisconnectFailureLimit = '1'
        PackageCheckFailuresBeforeRestart = '2'; PackageCheckRecoveryCyclesBeforeRestore = '2'; PackageCheckRetryDelay = '10'
        MaxRestoringInstances = '1'; RestoreBackupFile = ''; RecoveryMode = 'Backup'; RecoveryTemplateId = '0'; ResetInstanceCount = '15'
        MaxInstanceLaunchAttempts = '3'; LauncherRelaunchDelay = '3'; MaxServerLinkAttempts = '0'
        MonitorGame = '1'; GameCheckInterval = '5'; RobloxEndpointInterval = '10'; RobloxEndpointProxy = ''
        }
    $capturedDefaults=Get-LauncherDefaultConfigValues
    foreach($key in $capturedDefaults.Keys){$values[$key]=$capturedDefaults[$key]}
    $seen = @{}
    $numberedLinks = @{}
    foreach ($line in [IO.File]::ReadAllLines($Path)) {
        $line = $line.Trim()
        if (-not $line -or $line.StartsWith('#') -or $line.StartsWith(';')) { continue }
        $parts = $line -split '=', 2
        if ($parts.Count -ne 2) { throw "Invalid config line: $line" }
        $key = ConvertTo-LauncherConfigKey $parts[0].Trim()
        if($key -in @('CloudflareOpenTimeout','CloudflareConnectTimeout','CloudflarePollInterval','CloudflareRetryDelay','CloudflareTimeoutLimit','MaxCloudflareAttempts')){continue}
        if ($key -eq 'LdPlayerIds') { throw 'Replace LdPlayerIds with ExcludedLdPlayerIds. The script discovers all other instances automatically.' }
        $isNumberedLink=$key -match '^ServerLink\.([1-9][0-9]*)$'
        $linkNumber=0
        if ($isNumberedLink -and -not [int]::TryParse($Matches[1],[ref]$linkNumber)) { throw "Invalid server-link number: $key" }
        if (-not $values.ContainsKey($key) -and -not $isNumberedLink) { throw "Unknown config setting: $key. Use numbered ServerLink.1, ServerLink.2 entries for server links." }
        if ($seen.ContainsKey($key)) { throw "Duplicate config setting: $key" }
        $seen[$key] = $true
        if ($isNumberedLink) { $numberedLinks[$linkNumber]=$parts[1].Trim() }
        else { $values[$key] = $parts[1].Trim() }
    }
    
    if (-not $seen.ContainsKey('GamePackage') -and $seen.ContainsKey('LauncherPackage')) {
        $values.GamePackage = $values.LauncherPackage
    }
    $packageText=$values.GamePackage
    if ($seen.ContainsKey('GamePackages')) { $packageText=$values.GamePackages }
    $packages=New-Object 'System.Collections.Generic.List[string]'
    foreach ($package in $packageText.Split(',')) {
        $package=$package.Trim()
        if ($package -notmatch '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$') {
            throw 'GamePackages must contain Android package names separated by commas.'
        }
        if (-not $packages.Contains($package)) { $packages.Add($package) }
    }
    $values.GamePackages=$packages.ToArray()
    $values.GamePackage=$packages[0]
    $values.LauncherPackage=$packages[0]
    if ($values.GameReadyLogMarker -and $values.GameReadyLogMarker -notmatch '^[A-Za-z][A-Za-z0-9_]{0,79}$') {
        throw 'GameReadyLogMarker must be a single log word (letters, numbers, underscore), or blank.'
    }
    
    $ids = New-Object 'System.Collections.Generic.List[int]'
    foreach ($value in $values.ExcludedLdPlayerIds.Split(',')) {
        if (-not $values.ExcludedLdPlayerIds) { break }
        $number = 0
        if ($value.Trim() -notmatch '^\d+$' -or -not [int]::TryParse($value.Trim(), [ref]$number)) {
            throw 'ExcludedLdPlayerIds must be blank or contain nonnegative IDs separated by commas, such as 0,1,2.'
        }
        if (-not $ids.Contains($number)) { $ids.Add($number) }
    }
    if($values.RecoveryMode -notin @('Template','Backup')){throw 'RecoveryMode must be Template or Backup.'}
    $templateId=0
    if(-not [int]::TryParse($values.RecoveryTemplateId,[ref]$templateId) -or $templateId -lt 0){throw 'RecoveryTemplateId must be a nonnegative instance ID.'}
    $values.RecoveryTemplateId=0
    if(-not $ids.Contains(0)){$ids.Add(0)}
    $values.ExcludedLdPlayerIds = $ids.ToArray()
    $snapshotId=-1
    if ($values.LogSnapshotLdPlayerId -ne '' -and ($values.LogSnapshotLdPlayerId -notmatch '^\d+$' -or -not [int]::TryParse($values.LogSnapshotLdPlayerId,[ref]$snapshotId))) {
        throw 'LogSnapshotLdPlayerId must be blank (disabled) or a nonnegative LDPlayer index.'
    }
    $values.LogSnapshotLdPlayerId=$snapshotId
    $values.LogSnapshotDirectory=Join-Path (Get-LauncherConfigRoot $Path) 'logs'
    $values.UniversalAdbInterval=Get-UniversalAdbInterval $values
    $values.PollInterval=$values.UniversalAdbInterval;$values.MinCheckDelay=$values.UniversalAdbInterval
    foreach ($key in @('MaxLoadingInstances', 'EmulatorsPerServerLink', 'LdPlayerOpenTimeout',   'LauncherOpenTimeout', 'GameJoinTimeout', 'GameHomeTimeout', 'AppStateRecoveryTimeout', 'EarlyDisconnectWindowSeconds', 'CommandTimeout', 'PollInterval', 'MinCheckDelay', 'RetryDelay', 'InstanceLaunchDelay', 'InstanceRelaunchDelay', 'MaxInstanceLaunchAttempts',  'LauncherRelaunchDelay', 'MaxServerLinkAttempts', 'MonitorGame', 'GameCheckInterval','RobloxEndpointInterval',  'SkipRepairNextStart','PackageCheckRetryDelay')) {
        $number = 0
        $minimum = 1
        if ($key -in @('RetryDelay', 'InstanceLaunchDelay', 'InstanceRelaunchDelay', 'MaxInstanceLaunchAttempts',  'LauncherRelaunchDelay', 'MaxServerLinkAttempts', 'MonitorGame','SkipRepairNextStart')) { $minimum = 0 }
        if (-not [int]::TryParse($values[$key], [ref]$number) -or $number -lt $minimum -or $number -gt 86400) {
            throw "$key must be a whole number from $minimum to 86400."
        }
        $values[$key] = $number
    }
    
    $values.Remove('MaxLoadingApps')
    foreach($key in @('LoadingInstanceThreshold','MaxLoadingInstancesAboveThreshold')){
        if($key -eq 'MaxLoadingInstancesAboveThreshold' -and -not $values[$key]){$values[$key]=[string]$values.MaxLoadingInstances}
        $number=0;$minimum=if($key -eq 'LoadingInstanceThreshold'){0}else{1}
        if(-not [int]::TryParse([string]$values[$key],[ref]$number) -or $number -lt $minimum -or $number -gt 1000){throw "$key must be a whole number from $minimum to 1000."}
        $values[$key]=$number
    }
    $restartHours=0.0
    if (-not [double]::TryParse($values.AutoRestartHours,[Globalization.NumberStyles]::AllowDecimalPoint,[Globalization.CultureInfo]::InvariantCulture,[ref]$restartHours) -or [double]::IsNaN($restartHours) -or [double]::IsInfinity($restartHours) -or $restartHours -lt 0 -or $restartHours -gt 87600) { throw 'AutoRestartHours must be 0 (disabled) or a positive number of hours, such as 6 or 1.5.' }
    $values.AutoRestartHours=$restartHours
    if ($values.MonitorGame -gt 1) { throw 'MonitorGame must be 0 (off) or 1 (on).' }
    
    if ($values.SkipRepairNextStart -gt 1) { throw 'SkipRepairNextStart must be 0 (off) or 1 (on).' }
    foreach($key in @('InstanceOpenTimeoutLimit','GameOpenTimeoutLimit','AppCrashLimit','AppAttemptFailureLimit','EarlyDisconnectFailureLimit','MaxRestoringInstances','PackageCheckFailuresBeforeRestart','PackageCheckRecoveryCyclesBeforeRestore')){
        $number=0
        if(-not [int]::TryParse($values[$key],[ref]$number) -or $number -lt 1 -or $number -gt 1000){throw "$key must be a whole number from 1 to 1000."}
        $values[$key]=$number
    }
    $resetCount=0
    if(-not [int]::TryParse([string]$values.ResetInstanceCount,[ref]$resetCount) -or $resetCount -lt 0 -or $resetCount -gt 1000){throw 'ResetInstanceCount must be a whole number from 0 to 1000, excluding template 0.'}
    $values.ResetInstanceCount=$resetCount
    $columns=0
    if(-not [int]::TryParse([string]$values.InstancesPerRow,[ref]$columns) -or $columns -lt 1 -or $columns -gt 50){throw 'InstancesPerRow must be a whole number from 1 to 50.'}
    $values.InstancesPerRow=$columns
    if([string]$values.AllEmulatorsUsePlaceId -notin @('0','1')){throw 'AllEmulatorsUsePlaceId must be 0 or 1.'}
    Assert-LauncherEndpointProxy ([string]$values.RobloxEndpointProxy)

    foreach($key in @('VpnPollInterval','VpnFailuresBeforeInstanceRestoration')){$number=0;if(-not [int]::TryParse([string]$values[$key],[ref]$number) -or $number -lt 1 -or $number -gt 86400){throw "$key must be a whole number from 1 to 86400."};$values[$key]=$number}
    foreach($key in @('PiaProtectedTimeout')){$number=0;if(-not [int]::TryParse([string]$values[$key],[ref]$number) -or $number -lt 1 -or $number -gt 86400){throw "$key must be a whole number from 1 to 86400."};$values[$key]=$number}
    $values.PiaServerGroup=ConvertTo-LauncherPiaPoolSelection ([string]$values.PiaServerGroup)
    $values.LauncherVpnOnly=($env:LAUNCHER_VPN_ONLY -eq '1')
    $values.ConfigFilePath=[IO.Path]::GetFullPath($Path)
    
    if ($seen.ContainsKey('LdConsolePath') -and -not $seen.ContainsKey('LdPlayerInstallPath')) {
        $values.LdPlayerInstallPath = [IO.Path]::GetDirectoryName($values.LdConsolePath)
    }
    $installFolder = [Environment]::ExpandEnvironmentVariables($values.LdPlayerInstallPath.Trim('"'))
    if (-not (Test-Path -LiteralPath $installFolder -PathType Container)) {
        throw "LDPlayer install folder was not found: $installFolder"
    }
    $values.LdPlayerInstallPath = $installFolder
    $values.LdConsolePath = ''
    foreach ($toolName in @('ldconsole.exe', 'dnconsole.exe')) {
        $toolPath = Join-Path $installFolder $toolName
        if (Test-Path -LiteralPath $toolPath -PathType Leaf) {
            $values.LdConsolePath = $toolPath
            break
        }
    }
    if (-not $values.LdConsolePath) {
        throw "Neither ldconsole.exe nor dnconsole.exe was found in $installFolder."
    }
    if ($values.GamePackage -notmatch '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$') {
        throw 'GamePackage must be an Android package name, such as com.roblox.client.'
    }
    $links=New-Object 'System.Collections.Generic.List[string]'
    $entries=@($numberedLinks.Keys | Sort-Object | ForEach-Object {$numberedLinks[$_]})
    if ($numberedLinks.Count -eq 0) { $entries=@($values.ServerLink) }
    foreach ($link in $entries) {
        if (-not $link) { continue }
        $uri=$null
        if (-not [Uri]::TryCreate($link,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -ne 'https') { throw 'Each ServerLink entry must be a complete https link.' }
        if ($links.Contains($link)) { throw 'Duplicate server link. Add a different server link for each group of emulators.' }
        $links.Add($link)
    }
    
    $values.ServerLinks=$links.ToArray()
    $values.ServerLink=if($links.Count){$links[0]}else{''}
    
    $hash=[Security.Cryptography.SHA256]::Create()
    try{$installDigest=[BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes([IO.Path]::GetFullPath($values.LdPlayerInstallPath).ToLowerInvariant()))).Replace('-','')}finally{$hash.Dispose()}
    $values.RestoreMutexName='Local\CodexJoinerRestore-'+$installDigest.Substring(0,24)
    $values.RestoreStateDirectory=Initialize-LauncherRecoveryStateDirectory $values
    return $values
}

function Initialize-LauncherRecoveryStateDirectory {
    param($Settings,[string]$LegacyDirectory='')
    $configPath=if($Settings.ConfigFilePath){$Settings.ConfigFilePath}else{$Settings.ConfigFilePath}
    $directory=(Get-LauncherConfigRoot $configPath)
    if($Settings.RestoreMutexName -notmatch '-([A-Fa-f0-9]{24})$'){throw 'The recovery-state installation identity is unavailable.'}
    $digest=$Matches[1].ToUpperInvariant();$root=Join-Path $directory 'restore';$target=Join-Path $root $digest
    if(-not $LegacyDirectory){$LegacyDirectory=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) ('CodexJoiner\restore\'+$digest)}
    $legacy=[IO.Path]::GetFullPath($LegacyDirectory);$legacyParent=[IO.Path]::GetDirectoryName($legacy)
    Assert-LauncherManagedPath $root $directory;Assert-LauncherManagedPath $target $root
    Assert-LauncherManagedPath $legacy $legacyParent
    if($legacy -ieq $target){throw 'The legacy and local recovery-state folders must be different.'}
    $mutex=New-Object Threading.Mutex $false,$Settings.RestoreMutexName
    $commit=New-Object Threading.Mutex $false,($Settings.RestoreMutexName+'-NewInstance');$held=$false;$commitHeld=$false
    try{
        try{$held=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$held=$true}
        if($held){try{$commitHeld=$commit.WaitOne(0)}catch [Threading.AbandonedMutexException]{$commitHeld=$true}}
        if(-not $held -or -not $commitHeld){throw 'Recovery state is in use. Wait for the active replacement before moving its state.'}
        $null=[IO.Directory]::CreateDirectory($target)
        if(-not [IO.Directory]::Exists($legacy)){return $target}
        $directories=New-Object 'System.Collections.Generic.List[string]';$directories.Add($legacy)
        $files=New-Object 'System.Collections.Generic.List[object]'
        for($index=0;$index -lt $directories.Count;$index++){
            foreach($item in @(Get-ChildItem -LiteralPath $directories[$index] -Force)){
                Assert-LauncherManagedPath $item.FullName $legacy
                if($item.PSIsContainer){$directories.Add($item.FullName);continue}
                if($item.Name -match '^restore-\d+-[a-f0-9]{32}[.]json$'){
                    $record=ConvertFrom-Json ([IO.File]::ReadAllText($item.FullName))
                    if((Test-RestoreProcessAlive $record.WorkerPid $record.WorkerStartTicks) -or (Test-RestoreProcessAlive $record.NativePid $record.NativeStartTicks)){throw 'An existing worker still owns legacy recovery state. Stop that tool before migrating its files.'}
                }
                $relative=$item.FullName.Substring($legacy.TrimEnd('\').Length+1);$destination=Join-Path $target $relative
                Assert-LauncherManagedPath $destination $target
                $hash=(Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash
                if([IO.File]::Exists($destination) -and (Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash -cne $hash){throw 'Local and legacy recovery-state files differ. Both versions were kept; migration did not overwrite either file.'}
                $files.Add(@{Source=$item.FullName;Target=$destination;Hash=$hash})
            }
        }
        
        
        foreach($file in $files){
            $null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file.Target))
            if(-not [IO.File]::Exists($file.Target)){
                $temp=$file.Target+'.migration-'+[guid]::NewGuid().ToString('N')+'.tmp'
                try{
                    [IO.File]::Copy($file.Source,$temp,$false);Flush-ReplacementFile $temp
                    if((Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash -cne $file.Hash){throw 'Recovery-state copy verification failed. Legacy files were kept.'}
                    [IO.File]::Move($temp,$file.Target)
                }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
            }
            if((Get-FileHash -LiteralPath $file.Target -Algorithm SHA256).Hash -cne $file.Hash){throw 'Local recovery-state verification failed. Legacy files were kept.'}
        }
        foreach($file in $files){
            if((Get-FileHash -LiteralPath $file.Source -Algorithm SHA256).Hash -cne $file.Hash){throw 'Legacy recovery state changed during migration. The remaining files were kept.'}
            [IO.File]::Delete($file.Source)
        }
        foreach($path in @($directories|Sort-Object Length -Descending)){if([IO.Directory]::Exists($path) -and [IO.Directory]::GetFileSystemEntries($path).Length -eq 0){[IO.Directory]::Delete($path,$false)}}
        return $target
    }finally{if($commitHeld){$commit.ReleaseMutex()};$commit.Dispose();if($held){$mutex.ReleaseMutex()};$mutex.Dispose()}
}

function Get-SelectedLdPlayerIds {
    param($Settings)
    $Config=$Settings;$listing=Invoke-Ld -Arguments @('list2');$ids=[Collections.Generic.HashSet[int]]::new()
    foreach($line in $listing -split '\r?\n'){$fields=$line.Split(',');$id=0;if($fields.Count -ge 7 -and [int]::TryParse($fields[0],[ref]$id) -and $id -gt 0 -and $Settings.ExcludedLdPlayerIds -notcontains $id){$null=$ids.Add($id)}}
    foreach($id in Get-LauncherBackedUpIds $Settings){$null=$ids.Add([int]$id)}
    return @($ids|Where-Object{Test-LauncherServerGroupId $Settings ([int]$_)}|Sort-Object)
}

function Get-EmulatorServerAssignments {
    param($Settings)
    if($Settings.LauncherVpnOnly){foreach($id in @($Settings.LdPlayerIds|Sort-Object -Unique)){[pscustomobject]@{InstanceId=[int]$id;ServerLink='';LinkNumber=0}};return}
    if(-not $Settings.LauncherServerGroup){return @(Get-AllLauncherServerAssignments $Settings)}
    Assert-LauncherGroupServerLink ([string]$Settings.GroupServerLink) -Required
    foreach($id in @($Settings.LdPlayerIds|Sort-Object -Unique)){
        if(Test-LauncherServerGroupId $Settings ([int]$id)){[pscustomobject]@{InstanceId=[int]$id;ServerLink=$Settings.GroupServerLink;LinkNumber=[int]$Settings.LauncherServerGroup}}
    }
}

function ConvertTo-NativeArgument {
    param([string]$Value)
    if ($Value.Length -gt 0 -and $Value -notmatch '[\s"]') { return $Value }
    $escaped = [regex]::Replace($Value, '(\\*)"', '$1$1\"')
    $escaped = [regex]::Replace($escaped, '(\\+)$', '$1$1')
    return '"' + $escaped + '"'
}

function Test-StatusCheckCommand {
    param([string[]]$Arguments)
    if ($Arguments[0] -eq 'list2') { return $true }
    if ($Arguments[0] -ne 'adb') { return $false }
    $commandIndex = [array]::IndexOf($Arguments, '--command')
    if ($commandIndex -lt 0 -or $commandIndex + 1 -ge $Arguments.Count) { return $false }
    $command = $Arguments[$commandIndex + 1]
    return ($command -notmatch '^shell\s+(input|am|monkey|settings|rm)\b')
}

function Wait-StatusCheckSlot {
    param([int]$TimeoutSeconds)
    $minimum = [math]::Max(1, [int]$Config.MinCheckDelay)
    if ($script:LastStatusCheckFinishedTicks -gt 0) {
        $elapsed = ([Diagnostics.Stopwatch]::GetTimestamp() - $script:LastStatusCheckFinishedTicks) / [double][Diagnostics.Stopwatch]::Frequency
        $delay = $minimum - $elapsed
        if ($delay -gt 0) {
            if ($delay -ge $TimeoutSeconds) { throw [TimeoutException]::new('The check deadline expired while waiting for the minimum check interval.') }
            Start-Sleep -Milliseconds ([int][math]::Ceiling($delay * 1000))
        }
    }
}

function Clear-ProcessCheckCache {
    $script:ProcessCheckCacheTicks = 0
    $script:ProcessCheckCache = $null
    $script:AppCrashWindowCacheTicks=0
    $script:AppWindowSnapshotTicks=0
}

function Invoke-Ld {
    param([string[]]$Arguments, [int]$TimeoutSeconds = $Config.CommandTimeout)
    if($Arguments[0] -eq 'runapp' -and (Get-NoRootRootMode)){throw 'App launches are blocked while root is ON.'}
    $TimeoutSeconds=[math]::Max(10,$TimeoutSeconds)
    if($Arguments[0] -eq 'runapp' -and $Arguments[-1] -ceq $Config.GamePackage){
        Enter-EmulatorLoadingSlot
        Prepare-GameAppDataForOpening -Package $Config.GamePackage
    }
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $isCheck = Test-StatusCheckCommand -Arguments $Arguments
    if ($isCheck) { if($Arguments[0] -ne 'adb'){Wait-StatusCheckSlot -TimeoutSeconds $TimeoutSeconds} }
    else { Clear-ProcessCheckCache }
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $Config.LdConsolePath
    $info.Arguments = (($Arguments | ForEach-Object { ConvertTo-NativeArgument $_ }) -join ' ')
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $info
    $started = $false;$adbLease=$null
    try {
        $adbLease=Enter-LauncherAdbInterval -Arguments $Arguments
        if($adbLease){$timer.Restart()}
        $remaining = [int](($TimeoutSeconds * 1000) - $timer.ElapsedMilliseconds)
        if ($remaining -le 0) { throw [TimeoutException]::new('The command deadline expired before execution.') }
        if (-not (Start-LauncherProcess $process 'LDPlayer command')) { throw 'LDPlayer command could not be started.' }
        $started = $true
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($remaining)) {
            try { $process.Kill() } catch {}
            if($Arguments[0] -eq 'runapp' -and $Arguments[-1] -ceq $Config.GamePackage){Register-FlowStageTimeout -Stage Game}
            throw (New-LdCommandTimeoutError "LDPlayer command exceeded $TimeoutSeconds seconds: $($Arguments -join ' ')")
        }
        $remaining = [int][math]::Max(1, ($TimeoutSeconds * 1000) - $timer.ElapsedMilliseconds)
        if (-not [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($stdout, $stderr), $remaining)) {
            if($Arguments[0] -eq 'runapp' -and $Arguments[-1] -ceq $Config.GamePackage){Register-FlowStageTimeout -Stage Game}
            throw (New-LdCommandTimeoutError "Timed out reading LDPlayer command result after $TimeoutSeconds seconds: $($Arguments -join ' ')")
        }
        $output = $stdout.Result + "`n" + $stderr.Result
        if($adbLease){$adbLease.Dispose();$adbLease=$null}
        if($Arguments[0] -eq 'adb' -and $script:PoolRole -and -not $script:ReplacementFileTransaction){
            $transportFailure=Get-AdbTransportFailure -StandardOutput $stdout.Result -StandardError $stderr.Result
            if($transportFailure){Confirm-AdbTransportFailure $transportFailure}
        }
        if ($process.ExitCode -ne 0) {
            $details=$output.Trim()
            if (-not $details) { $details="exit code $($process.ExitCode), no output" }
            throw ('LDPlayer command failed: ' + $details)
        }
        return $output.Trim()
    }
    finally {
        try{$process.Dispose()}finally{if($adbLease){$adbLease.Dispose()}}
        if ($isCheck -and $started) { $script:LastStatusCheckFinishedTicks = [Diagnostics.Stopwatch]::GetTimestamp() }
    }
}

function New-LdCommandTimeoutError {
    param([string]$Message)
    if($script:PoolRole -and $InstanceIndex -ge 0 -and -not $script:ReplacementFileTransaction){
        $script:PendingEmulatorRestore=$Message
        Write-FlowStatus ('Instance restoration queued: '+(Format-LauncherLogReason $Message)+'.') -Key ReplacementReason -Emulator
        $signal=[OperationCanceledException]::new($Message)
        $signal.Data['PoolNeedsSetup']=$true;$signal.Data['RestoreRequired']=$true;$signal.Data['LdCommandTimedOut']=$true
        return $signal
    }
    return [TimeoutException]::new($Message)
}

function Get-CommandBudget {
    param([datetime]$Deadline)
    $remaining = [int][math]::Ceiling(($Deadline - [datetime]::UtcNow).TotalSeconds)
    if ($remaining -le 0) { throw [TimeoutException]::new('The waiting period expired.') }
    return [math]::Min($Config.CommandTimeout, $remaining)
}

function Invoke-Android {
    param([string]$Command,[int]$TimeoutSeconds=$Config.CommandTimeout)
    if($Command -match '^shell\s+(?:am\s+start\b|monkey\b)' -and (Get-NoRootRootMode)){throw 'App launches are blocked while root is ON.'}
    Invoke-Ld -Arguments @('adb','--index',"$InstanceIndex",'--command',$Command) -TimeoutSeconds $TimeoutSeconds
}

function Get-InstanceInfo {
    param([int]$Id, [int]$TimeoutSeconds = $Config.CommandTimeout)
    $instances = Invoke-Ld -Arguments @('list2') -TimeoutSeconds $TimeoutSeconds
    foreach ($line in ($instances -split '\r?\n')) {
        $fields = $line.Split(',')
        if ($fields.Count -ge 7 -and $fields[0] -ceq "$Id") {
            return [pscustomobject]@{ Id = $Id; AndroidStarted = ($fields[4] -eq '1'); ProcessId = [int]$fields[5] }
        }
    }
    return $null
}

function Write-FlowStatus {
    param([string]$Message,[string]$Key='',[switch]$Emulator)
    if(-not $Message){return}
    $boot=if($script:CurrentEmulatorInstance){[string]$script:CurrentEmulatorInstance.ProcessId}else{[string]$script:NoRootReadyBoot}
    $identity="$InstanceIndex|$boot"
    if($script:FlowMessageIdentity -cne $identity -or -not $script:FlowMessages){$script:FlowMessageIdentity=$identity;$script:FlowMessages=@{}}
    $prefix="[LDPlayer $InstanceIndex]"
    $emulatorScope=$Emulator -or $Config.LauncherVpnOnly -or $script:RecoveryScope -in @('Startup','Packages','VPN') -or $script:ReplacementFileTransaction
    if(-not $emulatorScope -and $Config.GamePackages.Count -gt 1){$prefix+="[$($Config.GamePackage)]"}
    $channel=if($Key){$Key}else{'Last'}
    $cacheKey="$prefix|$channel"
    if($script:FlowMessages[$cacheKey] -ceq $Message){return}
    if($Message -match '^Status:'){
        foreach($oldKey in @($script:FlowMessages.Keys|Where-Object{$_ -like ($prefix+'|Retry*') -or $_ -ceq ($prefix+'|Recovery')})){$script:FlowMessages.Remove($oldKey)}
    }
    if($script:FlowMessages.Count -ge 128){$script:FlowMessages.Clear()}
    $script:FlowMessages[$cacheKey]=$Message
    Write-Host "$prefix $Message"
}

function Write-WorkerRetryStatus {
    param([Exception]$Failure,[int]$RetrySeconds,[switch]$ReplacementActive)
    $Config=$Config.Clone()
    $package=[string]$Failure.Data['GamePackage'];if(-not $package){$package=[string]$script:PoolActivePackage}
    if($package -and @($Config.GamePackages) -ccontains $package){$Config.GamePackage=$package}
    $delay=[math]::Max(1,$RetrySeconds);$reason=Format-LauncherLogReason $Failure.Message
    $label=if($ReplacementActive -and $script:PendingRecoveryKind -ne 'AdbConnection'){'Instance restoration paused'}elseif($ReplacementActive){'Instance restoration paused'}elseif($Failure.Data['InstanceInventoryUnavailable']){'Emulator list unavailable'}elseif($Failure.Data['GameStatusReadFailed']){'App status unavailable'}elseif($Failure.Data['PackageCheckUnavailable']){'Package check incomplete'}elseif($Failure.Data['RestoreRequired'] -or $Failure.Data['LdCommandTimedOut']){'Recovery pending'}elseif($script:RecoveryScope -eq 'VPN'){'VPN check failed'}elseif($script:RecoveryScope -in @('Startup','Packages')){'Setup paused'}else{'App check failed'}
    Write-FlowStatus "$label. Retrying every ${delay}s: $reason." -Key ("Retry|$ReplacementActive|$($script:RecoveryScope)")
}

function Set-BootRequestPhase {
    param([string]$Phase)
    if ($null -eq $script:BootRequestRecord) { return }
    $updated=$script:BootRequestRecord.Clone()
    $updated.Phase=$Phase
    [IO.File]::WriteAllText($script:BootRequestPath,($updated|ConvertTo-Json -Compress))
    $script:BootRequestRecord=$updated
}

function Get-LoadingLimitPolicy {
    param($Settings,$Inventory=$null)
    if($Settings.LauncherServerGroup -or $Settings.LauncherVpnOnly){
        $count=[math]::Max(1,@($Settings.LdPlayerIds|Sort-Object -Unique).Count)
        $running=0;if($null -ne $Inventory){$running=@($Inventory.Values|Where-Object{$_.ProcessId -gt 0 -or $_.AndroidStarted}).Count}
        return @{Limit=$count;RunningCount=$running;Threshold=0;LowLimit=$count;HighLimit=$count;WorkerCapacity=$count;Dynamic=$false}
    }
    $low=[math]::Max(1,[int]$Settings.MaxLoadingInstances);$high=$low;$threshold=0
    if($Settings.MaxLoadingInstancesAboveThreshold){$high=[math]::Max(1,[int]$Settings.MaxLoadingInstancesAboveThreshold)}
    if($Settings.LoadingInstanceThreshold){$threshold=[math]::Max(0,[int]$Settings.LoadingInstanceThreshold)}
    $dynamic=$threshold -gt 0 -and $low -ne $high
    $running=0;if($null -ne $Inventory){$running=@($Inventory.Values|Where-Object{$_.ProcessId -gt 0 -or $_.AndroidStarted}).Count}
    $limit=if($dynamic -and $running -gt $threshold){$high}else{$low}
    return @{Limit=$limit;RunningCount=$running;Threshold=$threshold;LowLimit=$low;HighLimit=$high;WorkerCapacity=[math]::Max($low,$high);Dynamic=$dynamic}
}

function New-BootScheduler {
    param($Settings,[string]$StateFile)
    
    
    $Settings.LdPlayerIds=@($Settings.LdPlayerIds|ForEach-Object{[int]$_}|Sort-Object -Unique)
    $policy=Get-LoadingLimitPolicy $Settings
    return @{Settings=$Settings;Directory=[IO.Path]::GetDirectoryName($StateFile);Active=@{};InitialPending=@($Settings.LdPlayerIds);LastPollTicks=0;ReadFailureReported=$false;CurrentLimit=$(if($policy.Dynamic){$null}else{$policy.LowLimit});RunningCount=$null}
}

function Read-DynamicLaunchGate {
    param([string]$Directory)
    $path=Join-Path $Directory 'boot-launch-gate.json'
    if(-not [IO.File]::Exists($path)){return $null}
    $gate=ConvertFrom-Json ([IO.File]::ReadAllText($path))
    if($gate.Version -ne 1 -or $gate.Owner -notmatch '^[a-f0-9]{32}$' -or $gate.Id -lt 0 -or [long]$gate.CreatedTicks -le 0){throw 'The pending emulator launch reservation is invalid.'}
    return $gate
}

function Update-DynamicLaunchGate {
    param($Scheduler,[object[]]$Records,$ReserveRecord=$null)
    $mutex=New-Object Threading.Mutex $false,$Scheduler.Settings.PoolLaunchMutexName;$held=$false
    try{
        try{$held=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$held=$true}
        if(-not $held){return @{Busy=$true;Owner=''}}
        $gate=Read-DynamicLaunchGate $Scheduler.Directory
        if($gate){
            
            $owner=@($Records|Where-Object{$_.LaunchOwner -ceq $gate.Owner})|Select-Object -First 1
            $fresh=[long]$Scheduler.InventoryTicks -ge [long]$gate.CreatedTicks
            $row=if($owner -and $Scheduler.Inventory){$Scheduler.Inventory[[int]$owner.Id]}else{$null}
            $opened=$fresh -and $row -and $row.ProcessId -gt 0 -and ($owner.Id -ne $gate.Id -or $row.ProcessId -ne $gate.PreviousProcessId)
            if(-not $owner -or $opened -or ($fresh -and -not $owner.BusyRole -and $owner.Status -ne 'NeedsSetup')){
                [IO.File]::Delete((Join-Path $Scheduler.Directory 'boot-launch-gate.json'));$gate=$null
            }
        }
        if(-not $gate -and $ReserveRecord){
            if(-not $ReserveRecord.LaunchOwner){$ReserveRecord.LaunchOwner=[guid]::NewGuid().ToString('N')}
            $gate=@{Version=1;Owner=$ReserveRecord.LaunchOwner;Id=[int]$ReserveRecord.Id;PreviousProcessId=0;CreatedTicks=[datetime]::UtcNow.Ticks}
            Write-TemplateStageManifest (Join-Path $Scheduler.Directory 'boot-launch-gate.json') $gate
        }
        $Scheduler.LaunchOwnerId=if($gate){$logical=@($Records|Where-Object{$_.LaunchOwner -ceq $gate.Owner})|Select-Object -First 1;if($logical){[int]$logical.Id}else{[int]$gate.Id}}else{$null}
        return @{Busy=$false;Owner=$(if($gate){$gate.Owner}else{''});Id=$(if($gate){$gate.Id}else{$null})}
    }finally{if($held){$mutex.ReleaseMutex()};$mutex.Dispose()}
}

function Reserve-DynamicEmulatorLaunch {
    param($Current)
    if(-not $LaunchStateFile -or -not (Get-LoadingLimitPolicy $Config).Dynamic){return}
    
    
    $inventory=Get-BootInventory $Config;$policy=Get-LoadingLimitPolicy $Config $inventory
    $directory=[IO.Path]::GetDirectoryName($LaunchStateFile)
    $published=ConvertFrom-Json ([IO.File]::ReadAllText((Join-Path $directory 'loading-policy.json')))
    $allowed=@($published.Allowed|Sort-Object {[int]$_.Id}|Select-Object -First $policy.Limit|Where-Object{$_.Id -eq $InstanceIndex -and $_.Token -ceq $script:BootRequestRecord.Token})
    $gate=Read-DynamicLaunchGate $directory
    $control=if($PoolWorkerControl){$PoolWorkerControl}else{$script:BootRequestRecord}
    if(-not $control.LaunchOwner){$control.LaunchOwner=[guid]::NewGuid().ToString('N')}
    $otherLoads=[math]::Max(0,[int]$published.ActiveCount-1)
    if(Test-ThresholdLaunchWait $Config $inventory $InstanceIndex $otherLoads){
        
        
        if($gate -and $gate.Owner -ceq $control.LaunchOwner){[IO.File]::Delete((Join-Path $directory 'boot-launch-gate.json'))}
        $signal=[OperationCanceledException]::new('Waiting for a slot under the above-threshold loading limit before starting another emulator.')
        $signal.Data['PoolNeedsSetup']=$true;$signal.Data['DynamicLaunchDeferred']=$true;throw $signal
    }
    if(-not $published.Available -or -not $allowed.Count -or ($gate -and $gate.Owner -cne $control.LaunchOwner)){
        $signal=[OperationCanceledException]::new('Waiting for the preceding emulator to open and the running-count limit to allow another start.')
        $signal.Data['PoolNeedsSetup']=$true;$signal.Data['DynamicLaunchDeferred']=$true;throw $signal
    }
    if(-not $gate -or $gate.Id -ne $InstanceIndex){
        $gate=@{Version=1;Owner=$control.LaunchOwner;Id=$InstanceIndex;PreviousProcessId=$(if($Current){[int]$Current.ProcessId}else{0});CreatedTicks=[datetime]::UtcNow.Ticks}
        Write-TemplateStageManifest (Join-Path $directory 'boot-launch-gate.json') $gate
    }
}

function Test-ThresholdLaunchWait {
    param($Settings,$Inventory,[int]$Id,[int]$OtherLoads)
    $policy=Get-LoadingLimitPolicy $Settings $Inventory
    if(-not $policy.Dynamic -or $policy.HighLimit -ge $policy.LowLimit -or $policy.RunningCount -ne $policy.Threshold -or $OtherLoads -lt $policy.HighLimit){return $false}
    $row=$Inventory[$Id]
    return (-not $row -or ($row.ProcessId -le 0 -and -not $row.AndroidStarted))
}

function Publish-LoadingActionPolicy {
    param($Scheduler,$Policy,[bool]$Available=$true)
    
    
    $allowed=@(if($Available){foreach($id in @($Scheduler.Active.Keys|ForEach-Object{[int]$_}|Sort-Object|Select-Object -First $Policy.Limit)){
        @{Id=$id;Token=$Scheduler.Active[$id].Token}
    }})
    $record=@{Version=1;Available=$Available;RunningCount=$Policy.RunningCount;Limit=$Policy.Limit;Threshold=$Policy.Threshold;Dynamic=$Policy.Dynamic;ActiveCount=$Scheduler.Active.Count;Allowed=$allowed}
    $fingerprint=$record|ConvertTo-Json -Depth 5 -Compress
    if($Scheduler.ActionPolicyFingerprint -ceq $fingerprint){return}
    Write-TemplateStageManifest -Path (Join-Path $Scheduler.Directory 'loading-policy.json') -Manifest $record
    $Scheduler.ActionPolicyFingerprint=$fingerprint
}

function Test-LoadingActionPermission {
    if(-not $LaunchStateFile -or -not (Get-LoadingLimitPolicy $Config).Dynamic){return $true}
    try{
        $policy=ConvertFrom-Json ([IO.File]::ReadAllText((Join-Path ([IO.Path]::GetDirectoryName($LaunchStateFile)) 'loading-policy.json')))
        if($policy.Version -ne 1 -or -not $policy.Available){return $false}
        return @($policy.Allowed|Where-Object{[int]$_.Id -eq $InstanceIndex -and $_.Token -ceq $script:BootRequestRecord.Token}).Count -eq 1
    }catch{return $false}
}

function Wait-LoadingActionPermission {
    $reported=$false
    Assert-PoolSetupTurn
    while(-not (Test-LoadingActionPermission)){
        Assert-PoolSetupTurn
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while waiting for the current loading limit.')}
        if(-not $reported){Write-FlowStatus 'Loading limit reached. This emulator is waiting.';$reported=$true}
        Start-Sleep -Milliseconds 500
    }
    if($reported){Write-FlowStatus 'Loading slot available. Continuing setup.'}
}

function Get-BootInventory {
    param($Settings,[switch]$AllowUnavailable)
    $Config=$Settings
    $inventory=@{}
    if($AllowUnavailable){
        
        
        try{$listing=[string]({param($ProbeSettings)$Config=$ProbeSettings;Invoke-Ld -Arguments @('list2')}.InvokeReturnAsIs($Settings))}
        catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch{return $null}
    }else{$listing=Invoke-Ld -Arguments @('list2')}
    foreach($line in ($listing -split '\r?\n')){
        $fields=$line.Split(',')
        if($fields.Count -lt 7 -or $fields[0] -notmatch '^\d+$'){continue}
        $id=0;$uiPid=0;$vmPid=0
        if(-not [int]::TryParse($fields[0],[ref]$id) -or -not [int]::TryParse($fields[5],[ref]$uiPid) -or -not [int]::TryParse($fields[6],[ref]$vmPid)){continue}
        $inventory[$id]=[pscustomobject]@{Id=$id;ProcessId=$(if($uiPid -gt 0){$uiPid}else{$vmPid});UiProcessId=$uiPid;VmProcessId=$vmPid;AndroidStarted=($fields[4] -eq '1')}
    }
    if($inventory.Count -eq 0){if($AllowUnavailable){return $null};throw 'LDPlayer returned no usable boot-status records.'}
    return $inventory
}

function Update-BootScheduler {
    param($Scheduler,[int[]]$AliveIds)
    $settings=$Scheduler.Settings
    $now=[datetime]::UtcNow
    if ($Scheduler.LastPollTicks -gt 0 -and ($now.Ticks-$Scheduler.LastPollTicks)/[double][TimeSpan]::TicksPerSecond -lt [math]::Max(1,$settings.PollInterval)) { return }
    $Scheduler.LastPollTicks=$now.Ticks
    $requests=@{}
    foreach ($id in $settings.LdPlayerIds) {
        $file=Join-Path $Scheduler.Directory ("boot-request-$id.json")
        if (-not [IO.File]::Exists($file)) { continue }
        try {
            $request=[IO.File]::ReadAllText($file)|ConvertFrom-Json
            if ([int]$request.Id -eq $id -and $request.Token -match '^[a-f0-9]{32}$') { $requests[$id]=$request }
        } catch { } 
    }
    foreach ($id in @($Scheduler.Active.Keys)) {
        $active=$Scheduler.Active[$id]
        $request=$requests[$id]
        if ($AliveIds -notcontains $id -or ($request -and ($request.Token -ne $active.Token -or $request.Phase -in @('Finished','Failed','WaitingForData')))) {
            $Scheduler.Active.Remove($id)
        } elseif ($request.Phase -eq 'Waiting' -and [long]$active.ExpiresTicks -le $now.Ticks) {
            $Scheduler.Active.Remove($id)
        }
    }
    $Scheduler.InitialPending=@($Scheduler.InitialPending|Where-Object{$AliveIds -contains $_ -and -not $requests.ContainsKey($_)})
    $waiting=@($requests.Keys|Where-Object{$AliveIds -contains $_ -and $requests[$_].Phase -eq 'Waiting' -and -not $Scheduler.Active.ContainsKey($_)})
    if($Scheduler.ContainsKey('DispatchedSetupIds')){$waiting=@($waiting|Where-Object{$Scheduler.DispatchedSetupIds -contains [int]$_})}
    $policy=Get-LoadingLimitPolicy $settings
    if(-not $policy.Dynamic){
        $Scheduler.CurrentLimit=$policy.LowLimit
        if($waiting.Count -eq 0 -or $Scheduler.Active.Count -ge $policy.LowLimit){return}
        foreach($id in $Scheduler.Active.Keys){if(-not $requests.ContainsKey($id) -or $requests[$id].Phase -eq 'Waiting'){return}}
    }
    $inventory=$null
    try { $inventory=Get-BootInventory -Settings $settings -AllowUnavailable }
    catch [System.Management.Automation.PipelineStoppedException] { throw }
    catch [OperationCanceledException] { throw }
    catch {$inventory=$null}
    if($null -eq $inventory -or $inventory.Count -eq 0){
        if (-not $Scheduler.ReadFailureReported) { Write-Host 'LDPlayer inventory is temporarily unavailable (empty, invalid or failed response). New loading slots are paused; active workers and games remain running. Retrying the inventory read.' }
        $Scheduler.ReadFailureReported=$true
        if($policy.Dynamic){$Scheduler.CurrentLimit=0;Publish-LoadingActionPolicy $Scheduler $policy $false}
        return 
    }
    if($Scheduler.ReadFailureReported){Write-Host 'LDPlayer inventory is available again. Resuming the loading queue with the current running count.'}
    $Scheduler.ReadFailureReported=$false
    $policy=Get-LoadingLimitPolicy $settings $inventory
    if($policy.Dynamic -and $Scheduler.CurrentLimit -ne $policy.Limit){
        Write-Host "Loading limit: $($policy.Limit). Running: $($policy.RunningCount). Threshold: $($policy.Threshold)."
    }
    $Scheduler.CurrentLimit=$policy.Limit;$Scheduler.RunningCount=$policy.RunningCount
    $Scheduler.Inventory=$inventory;$Scheduler.InventoryTicks=[datetime]::UtcNow.Ticks
    Publish-LoadingActionPolicy $Scheduler $policy
    if($waiting.Count -eq 0){return}
    
    
    
    foreach($id in @($waiting|Where-Object{-not $inventory.ContainsKey([int]$_)})){
        if(Read-PendingInstanceRestoration $settings ([int]$id)){$inventory[[int]$id]=@{Id=[int]$id;ProcessId=0;AndroidStarted=$false;UiProcessId=0;VmProcessId=0}}
    }
    foreach($id in $Scheduler.Active.Keys){if(-not $requests.ContainsKey($id) -or $requests[$id].Phase -eq 'Waiting'){return}}
    if($Scheduler.Active.Count -ge $policy.Limit){return}
    $Scheduler.InitialPending=@($Scheduler.InitialPending|Where-Object{$inventory.ContainsKey($_)})
    $loading=New-Object 'System.Collections.Generic.HashSet[int]'
    foreach ($row in $inventory.Values) { if ($row.ProcessId -gt 0 -and -not $row.AndroidStarted -and ((-not $settings.LauncherServerGroup -and -not $settings.LauncherVpnOnly) -or $settings.LdPlayerIds -contains [int]$row.Id)) { $null=$loading.Add([int]$row.Id) } }
    foreach ($id in $Scheduler.Active.Keys) { $null=$loading.Add([int]$id) }
    
    $candidates=@($waiting|Where-Object{$inventory.ContainsKey($_) -and ($loading.Count -lt $policy.Limit -or $loading.Contains([int]$_))})
    $pendingEligible=@($Scheduler.InitialPending|Where-Object{$loading.Count -lt $policy.Limit -or $loading.Contains([int]$_)})
    if($Scheduler.ContainsKey('DispatchedSetupIds')){$pendingEligible=@($pendingEligible|Where-Object{$Scheduler.DispatchedSetupIds -contains [int]$_})}
    $priority=@(@($candidates)+@($pendingEligible)|ForEach-Object{[int]$_}|Sort-Object -Unique)
    $priority=@($priority|Sort-Object @{Expression={if($Scheduler.ReplacementPriorityIds -contains [int]$_){0}else{1}}},@{Expression={[int]$_}})
    
    
    if($null -ne $Scheduler.LaunchOwnerId -and $candidates -contains [int]$Scheduler.LaunchOwnerId){$priority=@([int]$Scheduler.LaunchOwnerId)}
    if ($priority.Count -eq 0 -or $candidates -notcontains $priority[0]) { return }
    $id=[int]$priority[0]
    $leaseSeconds=[math]::Max(60,[math]::Max($settings.InstanceLaunchDelay,$settings.InstanceRelaunchDelay)+$settings.CommandTimeout+$settings.LdPlayerOpenTimeout+60)
    if ($requests[$id].RestartRunning) { $leaseSeconds += 4*$settings.CommandTimeout+$settings.LdPlayerOpenTimeout+$settings.InstanceRelaunchDelay }
    $grant=@{Token=$requests[$id].Token;ExpiresTicks=$now.AddSeconds($leaseSeconds).Ticks.ToString()}
    $Scheduler.Active[$id]=@{Token=$grant.Token;ExpiresTicks=$grant.ExpiresTicks}
    try{
        Publish-LoadingActionPolicy $Scheduler $policy
        [IO.File]::WriteAllText((Join-Path $Scheduler.Directory ("boot-grant-$id.json")),($grant|ConvertTo-Json -Compress))
    }catch{
        $Scheduler.Active.Remove($id)
        Publish-LoadingActionPolicy $Scheduler $policy
        throw
    }
    $null=$loading.Add($id)
    Write-Host "[LDPlayer $id] Setup slot granted ($($loading.Count)/$($policy.Limit))."
}

function Request-EmulatorLoadingSlot {
    param([switch]$RestartRunning)
    Assert-PoolSetupTurn
    if ($script:BootRequestRecord.Phase -eq 'SettingUp') { Wait-LoadingActionPermission;return }
    $directory=[IO.Path]::GetDirectoryName($LaunchStateFile)
    $script:BootRequestPath=Join-Path $directory ("boot-request-$InstanceIndex.json")
    $script:BootRequestRecord=@{Id=$InstanceIndex;Token=[guid]::NewGuid().ToString('N');Phase='Waiting';RestartRunning=[bool]$RestartRunning}
    Set-BootRequestPhase -Phase Waiting
    $grantPath=Join-Path $directory ("boot-grant-$InstanceIndex.json")
    $policy=Get-LoadingLimitPolicy $Config
    $limitText=if($policy.Dynamic){"$($policy.LowLimit) slots at/below $($policy.Threshold) running, $($policy.HighLimit) above"}else{"maximum $($policy.LowLimit)"}
    Write-FlowStatus 'Waiting for a setup slot.' -Key SetupQueue -Emulator
    $healthyCheckAt=[datetime]::UtcNow.AddSeconds([math]::Max(3,[int]$Config.GameCheckInterval))
    while ($true) {
        Assert-PoolSetupTurn
        try {
            $grant=[IO.File]::ReadAllText($grantPath)|ConvertFrom-Json
            if ($grant.Token -eq $script:BootRequestRecord.Token -and [long]$grant.ExpiresTicks -gt [datetime]::UtcNow.Ticks) { return $grant }
        } catch { }
        if($script:PoolRole -eq 'Setup' -and $PoolWorkerControl -and [datetime]::UtcNow -ge $healthyCheckAt){
            $healthyCheckAt=[datetime]::UtcNow.AddSeconds([math]::Max(3,[int]$Config.GameCheckInterval))
            if(Complete-HybridHealthySetup $PoolWorkerControl){
                $done=[OperationCanceledException]::new('Both game apps are already in game; no setup action is needed.')
                $done.Data['PoolSetupCompleted']=$true;throw $done
            }
        }
        Start-Sleep -Seconds ([math]::Max(1,$Config.PollInterval))
    }
}

function Enter-EmulatorLoadingSlot {
    if (-not $LaunchStateFile) { return }
    if($script:BootRequestRecord.Phase -ne 'SettingUp'){
        $null=Request-EmulatorLoadingSlot
        Set-BootRequestPhase SettingUp
    }
    Wait-LoadingActionPermission
}

function Invoke-SpacedEmulatorLaunch {
    param([switch]$Relaunch,[switch]$RestartRunning)
    $grant=Request-EmulatorLoadingSlot -RestartRunning:$RestartRunning
    try {
        Invoke-ReservedEmulatorLaunch -Relaunch:$Relaunch -RestartRunning:$RestartRunning -Grant $grant
    }
    catch {
        if ($script:BootRequestRecord.Phase -eq 'Waiting') { Set-BootRequestPhase Failed }
        throw
    }
}

function Invoke-ReservedEmulatorLaunch {
    param([switch]$Relaunch,[switch]$RestartRunning,$Grant)
    if($Grant -and $script:BootRequestRecord.Phase -ne 'SettingUp' -and [long]$Grant.ExpiresTicks -le [datetime]::UtcNow.Ticks){throw [TimeoutException]::new('Setup slot expired before acknowledgement. Retrying through the queue.')}
    
    
    Set-BootRequestPhase SettingUp
    while($true){
    
    Wait-LoadingActionPermission
    $launchMutex=if(($Config.LauncherServerGroup -or $Config.LauncherVpnOnly)){$LaunchMutexName+'-Group-'+$InstanceIndex}else{$LaunchMutexName}
    $mutex = New-Object Threading.Mutex $false, $launchMutex
    $held = $false
    try {
        while (-not $held) {
            try { $held = $mutex.WaitOne(1000) }
            catch [Threading.AbandonedMutexException] { $held = $true }
        }
        $spacing = $Config.InstanceLaunchDelay
        if ($Relaunch) { $spacing = $Config.InstanceRelaunchDelay }
        if (-not ($Config.LauncherServerGroup -or $Config.LauncherVpnOnly) -and (Test-Path -LiteralPath $LaunchStateFile)) {
            $lastTicks = [long]([IO.File]::ReadAllText($LaunchStateFile))
            $last = [datetime]::new($lastTicks, [DateTimeKind]::Utc)
            $delay = $spacing - ([datetime]::UtcNow - $last).TotalSeconds
            if ($delay -gt 0) {
                Write-FlowStatus ('Waiting ' + [math]::Ceiling($delay) + ' seconds for the next launch slot...')
                Start-Sleep -Milliseconds ([int][math]::Ceiling($delay * 1000))
            }
        }
        if(-not (Test-LoadingActionPermission)){continue}
        $current=Get-InstanceInfo -Id $InstanceIndex
        if($null -eq $current -or $current.ProcessId -le 0 -or $RestartRunning){Reserve-DynamicEmulatorLaunch $current}
        if ($null -ne $current -and $current.ProcessId -gt 0) {
            if (-not $RestartRunning) { return }
            Write-FlowStatus 'Restart slot available. Closing running user apps first...'
            Set-EmulatorLiveObservation -EmulatorState Restarting -ResetApps
            Close-AppsBeforeEmulatorRestart
            Invoke-Ld -Arguments @('quit','--index',"$InstanceIndex") | Out-Null
            $closeDeadline=[datetime]::UtcNow.AddSeconds($Config.LdPlayerOpenTimeout)
            do {
                $current=Get-InstanceInfo -Id $InstanceIndex -TimeoutSeconds (Get-CommandBudget $closeDeadline)
                if ($null -eq $current -or $current.ProcessId -le 0) { break }
                Start-Sleep -Seconds ([math]::Max(1,$Config.PollInterval))
            } while ([datetime]::UtcNow -lt $closeDeadline)
            if ($null -ne $current -and $current.ProcessId -gt 0) { throw [TimeoutException]::new('LDPlayer did not close for restart.') }
            Start-Sleep -Seconds $Config.InstanceRelaunchDelay
        }
        if(-not (Test-LoadingActionPermission)){continue}
        Assert-PoolSetupTurn
        Apply-LauncherLaunchConfig $Config $InstanceIndex
        Write-FlowStatus 'Starting emulator...'
        Set-EmulatorLiveObservation -EmulatorState Starting -ResetApps
        $script:GameLinkSentAt=@{}
        
        
        try { Invoke-Ld -Arguments @('launch', '--index', "$InstanceIndex") | Out-Null }
        catch [TimeoutException] {Register-FlowStageTimeout -Stage Instance;throw}
        finally { if(-not ($Config.LauncherServerGroup -or $Config.LauncherVpnOnly)){[IO.File]::WriteAllText($LaunchStateFile, ([datetime]::UtcNow.Ticks).ToString())} }
        return
    }
    finally {
        if ($held) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
    }
}

function Close-AppsBeforeEmulatorRestart {
    
    
    $installed=Invoke-Android 'shell pm list packages -3'
    $packages=@($Config.GamePackages)
    foreach ($line in ($installed -split '\r?\n')) {
        if ($line -match '^package:([A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)+)\s*$') { $packages+= $Matches[1] }
    }
    $packages=@($packages|Where-Object{$_ -match '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$'}|Sort-Object -Unique)
    $command='shell for p in '+($packages -join ' ')+'; do if pidof $p >/dev/null 2>&1; then if ! am force-stop $p; then echo APP_CLOSE_FAILED:$p; exit 1; fi; if pidof $p >/dev/null 2>&1; then echo APP_CLOSE_FAILED:$p; exit 1; fi; fi; done'
    $result=Invoke-Android $command
    if ($result -match 'APP_CLOSE_FAILED:') { throw 'A running app did not close yet. Emulator restart will retry before closing LDPlayer.' }
    Invoke-Android 'shell sync' | Out-Null
    
    Start-Sleep -Seconds ([math]::Max(1,$Config.LauncherRelaunchDelay))
}



function Wait-FlowPause {
    param([int]$Seconds)
    for($remaining=$Seconds;$remaining -gt 0;$remaining--){
        if($script:PoolRole -eq 'Setup'){Assert-PoolSetupTurn}
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Tool stopped.')}
        Start-Sleep -Seconds 1
    }
}

function Ensure-SessionVpn {
    param([switch]$Force)
    Assert-PoolSetupTurn
    $capture=Read-LauncherPiaCaptureRequest
    if($capture){Invoke-LauncherCaptureCurrentPia $capture;return}
    $null=Get-LauncherPiaAvailableLocations $Config
    $reconnect=Read-LauncherPiaReconnect
    if(-not $reconnect -and -not $Force -and $script:VpnVerifiedBoot -eq $script:AppDataBootIdentity -and $script:AppDataBootIdentity -gt 0 -and $script:PiaVerifiedGroup -ceq $Config.PiaServerGroup){return}
    if(-not $script:PiaRejected){$script:PiaRejected=@{}}
    $script:RecoveryScope='VPN'
    $reusePiaScreen=$false
    while($true){
        try{
            if(Test-LauncherRunningGameApp){Set-LauncherPiaAssumedReady;$script:RecoveryScope='Game';return}
            if($script:PiaWaitingForLocation){$reserved=Get-LauncherPiaCandidate;$script:PiaReservedNext=@{Location=$reserved;Boot=$script:AppDataBootIdentity;Country=$Config.PiaServerGroup}}
            $name=if($script:PiaRecoveryPending){Get-LauncherPiaPendingProtected}else{$null}
            if(-not $name){
                if(-not $Config.LauncherVpnOnly -and [int]$script:VpnConnectionFailureCount -ge [int]$Config.VpnFailuresBeforeInstanceRestoration){Request-InstanceRestoration 'PIA reached the consecutive timeout limit.'}
                if($script:PiaRecoveryPending){Invoke-LauncherPiaRecovery}
                $name=Invoke-LauncherPiaConnection -ReuseVisibleScreen:$reusePiaScreen
                $reusePiaScreen=$false
            }
            if(-not (Test-LauncherPiaInternet)){
                Reject-LauncherPiaLocation $name
                $script:PiaRecoveryPending=$false;$script:PiaPendingProtected=$null;$script:VpnVerifiedBoot=0
                $reusePiaScreen=$true
                Write-FlowStatus 'VPN ping check failed. Reconnecting; saved assignments stay unchanged.' -Key PiaPing -Emulator
                continue
            }
            $publicIp=Get-LauncherPiaPublicIp
            if(-not (Save-LauncherPiaSuccessfulAssignment $name $publicIp)){
                $script:PiaRecoveryPending=$false;$script:PiaPendingProtected=$null;$script:VpnVerifiedBoot=0
                Write-FlowStatus 'VPN IP is already assigned to another emulator. Reconnecting to the same location before continuing.' -Key PiaPublicIp -Emulator
                continue
            }
            Write-FlowStatus ('VPN verified: 3 Google pings passed. Saved '+$name+' / '+$publicIp+'.') -Key PiaPing -Emulator
            Hide-LauncherPia
            if($reconnect){Complete-LauncherPiaReconnect ([string]$reconnect.Token)}
            $script:VpnConnectionFailureCount=0;$script:VpnVerifiedBoot=$script:AppDataBootIdentity;$script:PiaVerifiedGroup=$Config.PiaServerGroup;$script:PiaRejected=@{};$script:PiaRecoveryPending=$false;$script:PiaPendingProtected=$null;$script:PiaCaptureRetryBoot=0
            Write-FlowStatus ('PIA connected (green top bar): '+$name+'.') -Key PiaConnected -Emulator
            $script:RecoveryScope='Game';return
        }catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch [OperationCanceledException]{throw}
        catch [TimeoutException]{
            if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before PIA recovery.')}
            if($_.Exception.Data['PiaStartupVpnStatusUnavailable']){
                $failure=New-GameStatusReadError 'Android VPN connection status is unavailable.' $_.Exception
                $failure.Data['AndroidServiceReadFailed']=$true;throw $failure
            }
            if($_.Exception.Data['PiaReaderUnavailable']){
                Write-FlowStatus 'PIA controls are not ready. Retrying the reader transfer; the VPN is left unchanged.' -Key PiaReader -Emulator
                $script:PiaCaptureRetryBoot=$script:AppDataBootIdentity
                $waiting=[OperationCanceledException]::new('Waiting for the PIA UI reader transfer to verify.')
                $waiting.Data['PoolNeedsSetup']=$true;throw $waiting
            }
            if($_.Exception.Data['PiaScreenshotUnavailable']){
                $captureFailure=$_.Exception
                $script:PiaCaptureRetryBoot=$script:AppDataBootIdentity
                Write-FlowStatus ($captureFailure.Message+' Retrying the check; this does not count as a VPN failure.') -Key PiaCapture -Emulator
                if($captureFailure.Data['PiaCaptureStage'] -ceq 'Windows renderer capture' -or $captureFailure.Data['PiaCaptureStage'] -ceq 'emulator window lookup'){
                    $waiting=[OperationCanceledException]::new($captureFailure.Message)
                    $waiting.Data['PoolNeedsSetup']=$true;throw $waiting
                }
                $script:PiaRecoveryBoot=$script:AppDataBootIdentity
                Invoke-LauncherPiaRecovery -ScreenshotCheck
                $waiting=[OperationCanceledException]::new('Waiting for a PIA window capture. '+$captureFailure.Message)
                $waiting.Data['PoolNeedsSetup']=$true;throw $waiting
            }
            if($_.Exception.Data['PiaPublicIpUnavailable']){
                Write-FlowStatus $_.Exception.Message -Key PiaPublicIp -Emulator
                $script:PiaPendingProtected=@{Boot=$script:AppDataBootIdentity;Group=$Config.PiaServerGroup;Location=[string]$script:PiaSelectedLocation}
                $script:PiaRecoveryPending=$true;$script:PiaCaptureRetryBoot=$script:AppDataBootIdentity
                $waiting=[OperationCanceledException]::new('Waiting to verify the VPN public IP.');$waiting.Data['PoolNeedsSetup']=$true;throw $waiting
            }
            if($_.Exception.Data['PiaGameCheckUnavailable']){
                $failure=New-GameStatusReadError 'Android game-app process information is unavailable.' $_.Exception
                $failure.Data['AndroidServiceReadFailed']=$true;throw $failure
            }
            $rotateLocation=$_.Exception.Data['PiaConnectionTimeout'] -and -not (Read-LauncherPiaAssignment)
            if($rotateLocation){
                Reject-LauncherPiaLocation ([string]$script:PiaSelectedLocation)
                $script:PiaReservedNext=$null
                $script:PiaPendingProtected=$null
            }
            $script:VpnConnectionFailureCount=if($Config.LauncherVpnOnly){0}else{1+[int]$script:VpnConnectionFailureCount}
            $script:PiaRecoveryPending=$true;$script:PiaRecoveryBoot=$script:AppDataBootIdentity
            $message=if($Config.LauncherVpnOnly){'PIA connection timed out. Retrying: '+$_.Exception.Message}else{"PIA timeout $($script:VpnConnectionFailureCount)/$($Config.VpnFailuresBeforeInstanceRestoration): "+$_.Exception.Message}
            if($rotateLocation){$message+=' Trying another random location from the checked pool.'}
            Write-FlowStatus $message -Key PiaTimeout -Emulator
        }
    }
}



function Start-SelectedEmulator {
    param($InstanceInfo=$null)
    Assert-PoolSetupTurn
    Enter-EmulatorLoadingSlot
    if($script:PendingEmulatorRestore){Invoke-PendingEmulatorRestore}
    if($script:PendingInstanceRestoration){Request-InstanceRestoration 'An instance restoration is pending.'}
    if(-not $Config.LauncherVpnOnly -and -not (Get-DiskBackupEntry $Config $InstanceIndex)){throw 'This emulator has no complete session backup. Restart the tool to run offline preflight.'}
    $instance=Get-NoRootInstance
    if(Get-NoRootRootMode){Close-NoRootManagedInstance;Set-NoRootRootMode -Enabled $false;$instance=Get-NoRootInstance}
    $script:NoRootMaintenance=$false
    Start-NoRootBaseEmulator -InstanceInfo $instance
}

function Initialize-EmulatorWindowLayoutNative {
    if('LauncherEmulatorWindowLayout' -as [type]){return}
    $gate=[string]::Intern('Launcher.WindowLayout');[Threading.Monitor]::Enter($gate)
    try{if(-not ('LauncherEmulatorWindowLayout' -as [type])){Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading;
public static class LauncherEmulatorWindowLayout {
 [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left,Top,Right,Bottom; }
 [StructLayout(LayoutKind.Sequential)] struct Placement { public int Length,Flags,Show; public int MinX,MinY,MaxX,MaxY; public Rect Normal; }
 [StructLayout(LayoutKind.Sequential)] struct Point {public int X,Y;}
 [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)] struct MonitorInfo {public int Size;public Rect Monitor,Work;public uint Flags;[MarshalAs(UnmanagedType.ByValTStr,SizeConst=32)]public string Device;}
 [StructLayout(LayoutKind.Explicit,Size=220)] struct DisplayMode {[FieldOffset(68)]public ushort Size;[FieldOffset(76)]public int X;[FieldOffset(80)]public int Y;[FieldOffset(172)]public uint Width;[FieldOffset(176)]public uint Height;}
 public sealed class Geometry { public int Width,Height,ChromeWidth,ChromeHeight,ScalePercent; }
 public sealed class DpiScope : IDisposable {
  IntPtr previous;public bool Physical {get;private set;}
  internal bool Applied {get{return previous!=IntPtr.Zero;}}
  internal DpiScope(bool physical){
   try{previous=SetThreadDpiAwarenessContext(new IntPtr(physical?-4:-1));if(physical&&previous==IntPtr.Zero)previous=SetThreadDpiAwarenessContext(new IntPtr(-3));Physical=physical&&previous!=IntPtr.Zero;}
   catch(EntryPointNotFoundException){}catch(DllNotFoundException){}
  }
  public void Dispose(){if(previous!=IntPtr.Zero){SetThreadDpiAwarenessContext(previous);previous=IntPtr.Zero;}}
 }
 [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
 [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
 [DllImport("user32.dll")] static extern bool IsZoomed(IntPtr h);
 [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr h,int command);
 [DllImport("user32.dll")] static extern bool GetWindowPlacement(IntPtr h,ref Placement placement);
 [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
 [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h,out Rect r);
 [DllImport("user32.dll",SetLastError=true)] static extern bool SystemParametersInfo(uint a,uint p,out Rect r,uint f);
 [DllImport("user32.dll",SetLastError=true)] static extern bool SetWindowPos(IntPtr h,IntPtr after,int x,int y,int w,int height,uint flags);
 [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
 [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr window,uint flags);
 [DllImport("user32.dll")] static extern IntPtr MonitorFromPoint(Point point,uint flags);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern bool GetMonitorInfo(IntPtr monitor,ref MonitorInfo info);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern bool EnumDisplaySettings(string device,int mode,ref DisplayMode info);
 [DllImport("shcore.dll")] static extern int GetDpiForMonitor(IntPtr monitor,int type,out uint x,out uint y);
 [DllImport("shcore.dll")] static extern int GetScaleFactorForMonitor(IntPtr monitor,out int scale);
 [DllImport("shcore.dll")] static extern int GetProcessDpiAwareness(IntPtr process,out int awareness);
 [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access,bool inherit,int pid);
 [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
 public static DpiScope EnterPhysicalPixels(){return new DpiScope(true);}
 public static int ScaleFromMonitorDimensions(int physicalWidth,int physicalHeight,int logicalWidth,int logicalHeight){
  if(physicalWidth<=0||physicalHeight<=0||logicalWidth<=0||logicalHeight<=0)return 0;
  double x=physicalWidth/(double)logicalWidth,y=physicalHeight/(double)logicalHeight;
  if(Math.Abs(x-y)>0.02||x<0.5||x>10)return 0;
  return (int)Math.Round(x*100,MidpointRounding.AwayFromZero);
 }
 static int MonitorScale(IntPtr monitor){
  using(var scope=new DpiScope(false)){
   if(scope.Applied||Awareness(0)==0){
    var info=new MonitorInfo();info.Size=Marshal.SizeOf(typeof(MonitorInfo));
    var mode=new DisplayMode();mode.Size=(ushort)Marshal.SizeOf(typeof(DisplayMode));
    if(GetMonitorInfo(monitor,ref info)&&EnumDisplaySettings(info.Device,-1,ref mode)){
     int actual=ScaleFromMonitorDimensions((int)mode.Width,(int)mode.Height,info.Monitor.Right-info.Monitor.Left,info.Monitor.Bottom-info.Monitor.Top);
     if(actual!=0)return actual;
    }
   }
  }
  uint x,y;try{if(GetDpiForMonitor(monitor,0,out x,out y)==0&&x>=96&&x<=960)return (int)Math.Round(x*100.0/96,MidpointRounding.AwayFromZero);}catch(EntryPointNotFoundException){}catch(DllNotFoundException){}
  int scale;try{if(GetScaleFactorForMonitor(monitor,out scale)==0&&scale>=50&&scale<=1000)return scale;}catch(EntryPointNotFoundException){}catch(DllNotFoundException){}return 100;
 }
 static int Awareness(int pid){IntPtr process=pid==0?new IntPtr(-1):OpenProcess(0x1000,false,pid);if(process==IntPtr.Zero)return -1;try{int result;if(GetProcessDpiAwareness(process,out result)==0)return result;}catch(EntryPointNotFoundException){}catch(DllNotFoundException){}finally{if(pid!=0)CloseHandle(process);}return -1;}
 public static int PrimaryScalePercent(){return MonitorScale(MonitorFromPoint(new Point(),1));}
 public static int ConvertPixelUnits(int value,int sourceScale,int destinationScale){if(sourceScale<=0||destinationScale<=0)throw new ArgumentOutOfRangeException("scale");return Math.Max(0,(int)Math.Ceiling(value*(double)sourceScale/destinationScale));}
 public static bool PhysicalCoordinates(){using(var scope=EnterPhysicalPixels()){return scope.Physical;}}
 public static Rect PhysicalWindowRect(long handle){
  using(var scope=EnterPhysicalPixels()){
   Rect r;if(!GetWindowRect(new IntPtr(handle),out r))throw new InvalidOperationException("Emulator window bounds are unavailable.");
   if(!scope.Physical && Awareness(0)==0){
    var info=new MonitorInfo();info.Size=Marshal.SizeOf(typeof(MonitorInfo));var mode=new DisplayMode();mode.Size=(ushort)Marshal.SizeOf(typeof(DisplayMode));
    if(!GetMonitorInfo(MonitorFromWindow(new IntPtr(handle),2),ref info)||!EnumDisplaySettings(info.Device,-1,ref mode))throw new InvalidOperationException("Display scaling is unavailable.");
    double sx=mode.Width/(double)(info.Monitor.Right-info.Monitor.Left),sy=mode.Height/(double)(info.Monitor.Bottom-info.Monitor.Top);
    r=new Rect{Left=mode.X+(int)Math.Round((r.Left-info.Monitor.Left)*sx),Top=mode.Y+(int)Math.Round((r.Top-info.Monitor.Top)*sy),Right=mode.X+(int)Math.Round((r.Right-info.Monitor.Left)*sx),Bottom=mode.Y+(int)Math.Round((r.Bottom-info.Monitor.Top)*sy)};
   }
   return r;
  }
 }
 static bool Owned(IntPtr h,int pid) { uint owner; return pid>0 && IsWindow(h) && GetWindowThreadProcessId(h,out owner)!=0 && owner==(uint)pid; }
 public static Rect WorkArea() {
  using(var scope=EnterPhysicalPixels()){
  Rect r;if(!SystemParametersInfo(0x30,0,out r,0)||r.Right<=r.Left||r.Bottom<=r.Top)throw new InvalidOperationException("The usable screen area is unavailable.");return r;
  }
 }
 public static Geometry Measure(long handle,long renderer,int pid) {
  using(var scope=EnterPhysicalPixels()){
  var h=new IntPtr(handle);Rect outer;if(!Owned(h,pid))return null;
  if(IsIconic(h)) { var p=new Placement();p.Length=Marshal.SizeOf(typeof(Placement));if(!GetWindowPlacement(h,ref p))return null;outer=p.Normal; }
  else if(!GetWindowRect(h,out outer))return null;
  int width=outer.Right-outer.Left,height=outer.Bottom-outer.Top;if(width<=0||height<=0)return null;
  int displayScale=MonitorScale(MonitorFromWindow(h,2)),callerScale=scope.Physical||Awareness(0)!=0?100:displayScale;
  var g=new Geometry {Width=width,Height=height,ChromeWidth=ConvertPixelUnits(32,displayScale,callerScale),ChromeHeight=ConvertPixelUnits(36,displayScale,callerScale),ScalePercent=displayScale};Rect inner;
  if(!IsIconic(h)&&renderer!=0&&renderer!=handle&&IsWindow(new IntPtr(renderer))&&GetWindowRect(new IntPtr(renderer),out inner)) {
   int w=inner.Right-inner.Left,hgt=inner.Bottom-inner.Top;
   if(w>0&&hgt>0&&w<=width&&hgt<=height){int cap=ConvertPixelUnits(96,displayScale,callerScale);g.ChromeWidth=Math.Min(cap,width-w);g.ChromeHeight=Math.Min(cap,height-hgt);}
  }
  return g;
  }
 }
 public static bool Move(long handle,int pid,int x,int y,int width,int height) {
  using(var scope=EnterPhysicalPixels()){
  var h=new IntPtr(handle);if(!Owned(h,pid)||width<=0||height<=0)return false;
  for(int attempt=0;attempt<3;attempt++) {
   if(!Owned(h,pid))return false;
   if(IsIconic(h)||IsZoomed(h))ShowWindowAsync(h,9);
   if(!SetWindowPos(h,IntPtr.Zero,x,y,width,height,0x4000|0x0010|0x0004|0x0200|0x0400)){
    int error=Marshal.GetLastWin32Error();
    if(error==5)throw new InvalidOperationException("Windows blocked window access. Run launcher and LDPlayer with the same administrator permissions.");
    throw new System.ComponentModel.Win32Exception(error,"Windows could not move the emulator window");
   }
   for(int check=0;check<5;check++) {
    Rect actual;
    if(Owned(h,pid)&&!IsIconic(h)&&!IsZoomed(h)&&GetWindowRect(h,out actual)&&Math.Abs(actual.Left-x)<=2&&Math.Abs(actual.Top-y)<=2&&Math.Abs(actual.Right-actual.Left-width)<=2&&Math.Abs(actual.Bottom-actual.Top-height)<=2)return true;
    Thread.Sleep(40);
   }
  }
  Rect last;if(GetWindowRect(h,out last))throw new InvalidOperationException("Requested "+width+"x"+height+" at "+x+","+y+"; LDPlayer kept "+(last.Right-last.Left)+"x"+(last.Bottom-last.Top)+" at "+last.Left+","+last.Top+".");
  return false;
  }
 }
}

'@}}finally{[Threading.Monitor]::Exit($gate)}
}

function Request-EmulatorWindowLayout {
    param([int]$BootIdentity)
    if(-not $Config.WindowLayoutDirectory -or $BootIdentity -le 0){return}
    $key="$InstanceIndex|$BootIdentity"
    if($script:WindowLayoutRequestedBoot -ceq $key){return}
    try{
        $file=Join-Path $Config.WindowLayoutDirectory ("loaded-$InstanceIndex-$BootIdentity-"+[guid]::NewGuid().ToString('N')+'.json')
        Write-TemplateStageManifest $file @{Id=[int]$InstanceIndex;ProcessId=$BootIdentity;CreatedTicks=[datetime]::UtcNow.Ticks}
        $script:WindowLayoutRequestedBoot=$key
    }catch{Write-FlowStatus 'Window arrangement request was unavailable; emulator setup will continue.'}
}

function Get-EmulatorWindowInventory {
    param([string]$Listing,[int[]]$IncludedIds)
    foreach($line in ($Listing -split '\r?\n')){
        if($line -notmatch '^(\d+),(.*?),(-?\d+),(-?\d+),([01]),(-?\d+),(-?\d+)(?:,(\d+),(\d+),(\d+))?$'){continue}
        $id=[int]$Matches[1];$owner=[int]$Matches[6];$handle=[long]$Matches[3]
        if($IncludedIds -notcontains $id -or $owner -le 0 -or $handle -le 0){continue}
        $w=480;$h=270
        if($Matches[8] -and [int]$Matches[8] -gt 0){$w=[int]$Matches[8]}
        if($Matches[9] -and [int]$Matches[9] -gt 0){$h=[int]$Matches[9]}
        [pscustomobject]@{Id=$id;Handle=$handle;Renderer=[long]$Matches[4];ProcessId=$owner;AndroidStarted=($Matches[5] -eq '1');ResolutionWidth=$w;ResolutionHeight=$h}
    }
}

function Get-EmulatorHostWindowGeometry {
    param($Entry)
    return [LauncherEmulatorWindowLayout]::Measure($Entry.Handle,$Entry.Renderer,$Entry.ProcessId)
}

function Get-EmulatorWindowWorkArea {
    $rect=[LauncherEmulatorWindowLayout]::WorkArea()
    return @{Left=$rect.Left;Top=$rect.Top;Width=($rect.Right-$rect.Left);Height=($rect.Bottom-$rect.Top);ScalePercent=[LauncherEmulatorWindowLayout]::PrimaryScalePercent();PhysicalPixels=[LauncherEmulatorWindowLayout]::PhysicalCoordinates()}
}

function Get-EmulatorWindowLayoutPlan {
    param([object[]]$Windows,[int]$Columns,$WorkArea)
    if($Columns -lt 1 -or $Columns -gt 50){throw 'InstancesPerRow must be a whole number from 1 to 50.'}
    if(-not $Windows.Count){return @()}
    if($WorkArea.Width -le 0 -or $WorkArea.Height -le 0){throw 'The available screen size is unavailable.'}
    $ordered=@($Windows|Sort-Object {[int]$_.Id});$rows=[int][math]::Ceiling($ordered.Count/[double]$Columns)
    $gap=[math]::Max(0,[math]::Min(2,[math]::Floor(($WorkArea.Width-$Columns)/[double][math]::Max(1,$Columns-1))))
    $rowGap=[math]::Max(0,[math]::Min(2,[math]::Floor(($WorkArea.Height-$rows)/[double][math]::Max(1,$rows-1))))
    $rowSpace=[math]::Max(1,[int][math]::Floor(($WorkArea.Height-($rows-1)*$rowGap)/[double]$rows))
    $y=[int]$WorkArea.Top
    for($row=0;$row -lt $rows;$row++){
        $rowHeight=1
        for($column=0;$column -lt $Columns;$column++){
            $index=$row*$Columns+$column;if($index -ge $ordered.Count){break}
            $window=$ordered[$index]
            $left=[int][math]::Floor($column*($WorkArea.Width+$gap)/[double]$Columns)
            $right=[int][math]::Floor(($column+1)*($WorkArea.Width+$gap)/[double]$Columns)-$gap
            $width=[math]::Max(1,$right-$left)
            $ratio=if($window.ResolutionWidth -gt 0 -and $window.ResolutionHeight -gt 0){[double]$window.ResolutionHeight/$window.ResolutionWidth}else{9.0/16.0}
            $height=[int][math]::Ceiling([math]::Max(1,$width-[int]$window.ChromeWidth)*$ratio)+[int]$window.ChromeHeight
            $height=[math]::Max(1,[math]::Min($rowSpace,$height));$rowHeight=[math]::Max($rowHeight,$height)
            [pscustomobject]@{Columns=$Columns;Id=[int]$window.Id;Handle=$window.Handle;ProcessId=$window.ProcessId;X=([int]$WorkArea.Left+$left);Y=$y;Width=$width;Height=$height}
        }
        $y+=$rowHeight+$rowGap
    }
}

function Set-EmulatorHostWindowPlacement {
    param($Placement)
    return [LauncherEmulatorWindowLayout]::Move($Placement.Handle,$Placement.ProcessId,$Placement.X,$Placement.Y,$Placement.Width,$Placement.Height)
}

function Update-EmulatorWindowLayout {
    param($Settings,$State,[switch]$Force)
    if(-not $Force -and -not $Settings.WindowLayoutDirectory){return}
    $columnsChanged=if($Force){$false}else{Read-LauncherLiveWindowColumns $Settings $State}
    $files=@(if($Settings.WindowLayoutDirectory){Get-ChildItem -LiteralPath $Settings.WindowLayoutDirectory -Filter 'loaded-*.json' -File})
    if(-not $Force -and -not $columnsChanged -and (-not $files.Count -or [datetime]::UtcNow -lt $State.NextAttempt)){return}
    $directory=if($Settings.ConfigFilePath){(Get-LauncherConfigRoot $Settings.ConfigFilePath)}else{$Settings.WindowLayoutDirectory}
    $mutex=New-Object Threading.Mutex $false,((Get-LauncherRunPaths $directory).MutexName+'-Windows');$held=$false
    try{
    try{$held=$mutex.WaitOne($(if($Force){10000}else{0}))}catch [Threading.AbandonedMutexException]{$held=$true}
    if(-not $held){if($Force){throw 'Windows are already being arranged. Try again shortly.'};return}
    $State.NextAttempt=[datetime]::UtcNow.AddSeconds(5)
    $records=@()
    foreach($file in $files){
        try{$record=ConvertFrom-Json ([IO.File]::ReadAllText($file.FullName))}catch{continue}
        if($file.Name -notmatch '^loaded-\d+-\d+-[a-f0-9]{32}[.]json$' -or $record.Id -lt 0 -or $record.ProcessId -le 0){continue}
        if($Settings.LdPlayerIds -notcontains [int]$record.Id){[IO.File]::Delete($file.FullName);continue}
        $records+=@{File=$file.FullName;Record=$record}
    }
    if(-not $Force -and -not $columnsChanged -and -not $records.Count){return}
    $Config=$Settings
    $listing=Invoke-Ld -Arguments @('list2') -TimeoutSeconds ([math]::Min(10,$Settings.CommandTimeout))
    $included=$Settings.LdPlayerIds
    if($Force){$included=@(foreach($line in ($listing -split '\r?\n')){if($line -match '^(\d+),'){$id=[int]$Matches[1];if($Settings.ExcludedLdPlayerIds -notcontains $id){$id}}})}
    if($Settings.LauncherServerGroup){$included=@($included|Where-Object{Test-LauncherServerGroupId $Settings ([int]$_)})}
    $entries=@(Get-EmulatorWindowInventory $listing $included)
    if(-not $entries.Count){if($Force){return 0};return}
    Initialize-EmulatorWindowLayoutNative
    $windows=@()
    foreach($entry in $entries){
        $geometry=Get-EmulatorHostWindowGeometry $entry
        if(-not $geometry){continue}
        $windows+=@{Id=$entry.Id;Handle=$entry.Handle;ProcessId=$entry.ProcessId;ChromeWidth=$geometry.ChromeWidth;ChromeHeight=$geometry.ChromeHeight;ResolutionWidth=$entry.ResolutionWidth;ResolutionHeight=$entry.ResolutionHeight}
    }
    $ready=@($records|Where-Object{
        $event=$_.Record
        @($entries|Where-Object{$_.Id -eq $event.Id -and $_.ProcessId -eq $event.ProcessId -and $_.AndroidStarted}).Count -and
        @($windows|Where-Object{$_.Id -eq $event.Id -and $_.ProcessId -eq $event.ProcessId}).Count
    })
    if(-not $Force -and -not $columnsChanged -and -not $ready.Count){return}
    if(-not $Force){foreach($record in $ready){[IO.File]::Delete($record.File)}}
    $columns=10;if($Settings.InstancesPerRow){$columns=[int]$Settings.InstancesPerRow}
    $plan=@(if($Settings.LauncherServerGroup){Get-LauncherGroupWindowLayoutPlan $windows (Get-EmulatorWindowWorkArea) $included}else{Get-EmulatorWindowLayoutPlan $windows $columns (Get-EmulatorWindowWorkArea)})
    $failed=[Collections.Generic.List[string]]::new()
    foreach($placement in $plan){
        try{if(-not (Set-EmulatorHostWindowPlacement $placement)){$failed.Add("LDPlayer $($placement.Id): window closed or its process changed.")}}
        catch{$reason=$_.Exception.GetBaseException().Message;$failed.Add("LDPlayer $($placement.Id): $reason")}
    }
    if($failed.Count){throw ($failed -join ' ')}
    foreach($record in $records){
        $event=$record.Record
        $current=@($entries|Where-Object{$_.Id -eq $event.Id})|Select-Object -First 1
        if($ready -contains $record -or ($current -and $current.ProcessId -ne $event.ProcessId)){[IO.File]::Delete($record.File)}
    }
    if($Settings.LauncherServerGroup){$top=[int][math]::Ceiling($included.Count/2.0);$bottom=$included.Count-$top;Write-Host "Arranged $($plan.Count)/$($included.Count) group windows: $top top, $bottom bottom."}else{Write-Host "Arranged $($plan.Count) emulator windows in ascending ID order, $columns per row."}
    if($Force){return $plan.Count}
    }finally{if($held){$mutex.ReleaseMutex()};$mutex.Dispose()}
}


function Get-ScreenXml {
    param([datetime]$Deadline,[switch]$SkipAnr)
    $dump = Invoke-Android "shell uiautomator dump $UiDumpPath" -TimeoutSeconds (Get-CommandBudget $Deadline)
    if ($dump -notmatch 'dumped to:') { return $null }
    $raw = Invoke-Android "shell cat $UiDumpPath" -TimeoutSeconds (Get-CommandBudget $Deadline)
    try { $screen=[xml]$raw } catch { return $null }
    if (-not $SkipAnr -and $screen.SelectSingleNode('//node[@package="android" and @resource-id="android:id/aerr_wait"]')) {
        $null=Invoke-AndroidAnrWait -Screen $screen -Deadline $Deadline
        return $null
    }
    return ,$screen
}





function Wait-AppForeground {
    param([string]$Package, [int]$Seconds)
    $deadline = [datetime]::UtcNow.AddSeconds($Seconds)
    $samples = 0
    $pattern = '(?m)(?:mResumedActivity|ResumedActivity|topResumedActivity)\s*[:=][^\r\n]*\s' + [regex]::Escape($Package) + '/'
    while ([datetime]::UtcNow -lt $deadline) {
        if($script:PoolRole -eq 'Setup'){Assert-PoolSetupTurn}
        try { $activities = Invoke-Android 'shell dumpsys -t 5 activity activities' -TimeoutSeconds (Get-CommandBudget $deadline) }
        catch [TimeoutException] { return $false }
        if ($activities -match 'DUMP TIMEOUT') { return $false }
        if ($activities -match $pattern) {
            $samples++
            if ($samples -ge 2) { return $true }
        } else { $samples = 0 }
        Start-Sleep -Seconds $Config.PollInterval
    }
    return $false
}



function Convert-AppWindowsToPresentation {
    param([string]$Windows,[string]$Package)
    $result=[pscustomobject]@{State='Unknown';BubbleX=$null;BubbleY=$null}
    if($Windows -notmatch 'WINDOW MANAGER WINDOWS|mCurrentFocus=' -or $Windows -match 'DUMP TIMEOUT'){return $result}
    $owner='\bpackage='+[regex]::Escape($Package)+'(?:\s|$)'
    $blocks=[regex]::Matches($Windows,'(?ms)^\s*Window #\d+\s+Window\{[^\r\n]*\}:(?<body>.*?)(?=^\s*Window #\d+\s+Window\{|^\s*mGlobalConfiguration=|\z)')
    $visible=$false;$hidden=$false;$overlay=$null
    $screen=[regex]::Match($Windows,'\bmScreenRect=\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]')
    foreach($block in $blocks){
        $body=$block.Groups['body'].Value
        if($body -cnotmatch $owner){continue}
        $shown=$body -match '\bmHasSurface=true\b' -and $body -match '(?m)^\s*isVisible=true\s*$'
        if($body -match '\bty=(?:APPLICATION_OVERLAY|SYSTEM_ALERT)\b'){
            if($shown -and $screen.Success -and $body -match '\bmObscured=false\b' -and $body -match '(?m)^\s*isOnScreen=true\s*$'){
                $frame=[regex]::Match($body,'\bmFrame=\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]')
                if($frame.Success){
                    $left=[int]$frame.Groups[1].Value;$top=[int]$frame.Groups[2].Value;$right=[int]$frame.Groups[3].Value;$bottom=[int]$frame.Groups[4].Value
                    $sl=[int]$screen.Groups[1].Value;$st=[int]$screen.Groups[2].Value;$sr=[int]$screen.Groups[3].Value;$sb=[int]$screen.Groups[4].Value
                    $area=($right-$left)*($bottom-$top);$screenArea=($sr-$sl)*($sb-$st)
                    if($left -ge $sl -and $top -ge $st -and $right -le $sr -and $bottom -le $sb -and $right -gt $left -and $bottom -gt $top -and $area -le $screenArea*0.08){
                        $overlay=@{X=[int][math]::Floor(($left+$right)/2);Y=[int][math]::Floor(($top+$bottom)/2)}
                    }
                }
            }
            continue
        }
        if($shown){$visible=$true}
        elseif($body -match '\bty=(?:BASE_APPLICATION|APPLICATION)\b' -and
               $body -match '(?m)^\s*isVisible=false\s*$' -and $body -match '\bmViewVisibility=0x[48]\b'){$hidden=$true}
    }
    if($visible){$result.State='Visible'}
    elseif($hidden){
        $result.State='Background'
        if($overlay){$result.State='Minimized';$result.BubbleX=$overlay.X;$result.BubbleY=$overlay.Y}
    }
    return $result
}

function Get-GameAppPresentation {
    param([datetime]$Deadline,[switch]$Fresh,[switch]$CachedOnly,[int]$MaxAgeSeconds=0)
    $windows=$null
    if(-not $Fresh -and $script:AppWindowSnapshotInstance -eq $InstanceIndex -and $script:AppWindowSnapshotTicks -gt 0){
        $age=([Diagnostics.Stopwatch]::GetTimestamp()-$script:AppWindowSnapshotTicks)/[double][Diagnostics.Stopwatch]::Frequency
        $ttl=[math]::Max(1,$Config.GameCheckInterval)
        if($MaxAgeSeconds -gt 0){$ttl=[math]::Min($ttl,$MaxAgeSeconds)}
        if($CachedOnly){$ttl=[math]::Max($ttl,$Config.CommandTimeout*2)}
        if($age -lt $ttl){$windows=$script:AppWindowSnapshot}
    }
    if(-not $windows -and -not $CachedOnly){
        try{
            $windows=Invoke-GameStatusCommand -Command 'shell dumpsys -t 5 window windows' -Description 'read the game window visibility' -Deadline $Deadline
            if($windows -notmatch 'WINDOW MANAGER WINDOWS|mCurrentFocus=' -or $windows -match 'DUMP TIMEOUT'){throw (New-GameStatusReadError 'Android window visibility is unavailable.')}
            $script:AppWindowSnapshot=$windows;$script:AppWindowSnapshotInstance=$InstanceIndex;$script:AppWindowSnapshotTicks=[Diagnostics.Stopwatch]::GetTimestamp()
        }
        catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch [OperationCanceledException]{throw}
        catch{return [pscustomobject]@{State='Unknown';BubbleX=$null;BubbleY=$null}}
    }
    return (Convert-AppWindowsToPresentation -Windows $windows -Package $Config.GamePackage)
}





function Restore-GameAppWindow {
    param([datetime]$Deadline)
    
    Enter-EmulatorLoadingSlot
    $presentation=Get-GameAppPresentation -Deadline $Deadline -Fresh
    if($presentation.State -eq 'Visible'){return}
    if($presentation.State -notin @('Minimized','Background')){throw (New-GameStatusReadError 'The app window could not be verified before restoring it. The app was left untouched.')}
    Write-FlowStatus 'Game app is minimized or in the background. Bringing its existing window back without closing it...'
    if($null -ne $presentation.BubbleX -and $null -ne $presentation.BubbleY){
        Invoke-Android ('shell input tap '+$presentation.BubbleX+' '+$presentation.BubbleY) | Out-Null
    }else{Invoke-Ld -Arguments @('runapp','--index',"$InstanceIndex",'--packagename',$Config.GamePackage) | Out-Null}
    $samples=0;$lastState='Unknown'
    while([datetime]::UtcNow -lt $Deadline){
        Start-Sleep -Seconds ([math]::Max(1,$Config.PollInterval))
        $presentation=Get-GameAppPresentation -Deadline $Deadline -Fresh;$lastState=$presentation.State
        if($lastState -eq 'Visible'){$samples++}else{$samples=0}
        if($samples -ge 2){Write-FlowStatus 'Existing app window is visible. Checking game status.';return}
    }
    if($lastState -eq 'Unknown'){throw (New-GameStatusReadError 'App window visibility could not be read after restoring it. Retrying without assuming a game failure.')}
    Register-FlowStageTimeout -Stage Game
    throw [TimeoutException]::new('The minimized app did not become visible within its opening timeout.')
}



function New-GameStatusReadError {
    param([string]$Message,[Exception]$Cause)
    $failure=[InvalidOperationException]::new($Message,$Cause)
    $failure.Data['GameStatusReadFailed']=$true
    $failure.Data['GamePackage']=[string]$Config.GamePackage
    return $failure
}

function Get-GameStatusCommandBudget {
    param([datetime]$Deadline)
    $remaining=[math]::Ceiling(($Deadline-[datetime]::UtcNow).TotalSeconds)
    
    
    $minimum=[math]::Max(10,([double]$Config.MinCheckDelay+2))
    if ($remaining -lt $minimum) {
        $available=[math]::Max(0,$remaining)
        $failure=New-GameStatusReadError "Only $available seconds remained; the next status command requires at least $minimum seconds. No command was started."
        $failure.Data['GameStatusDeadlineApproaching']=$true
        throw $failure
    }
    return [int][math]::Max(10,[math]::Min($Config.CommandTimeout,$remaining))
}

function Invoke-GameStatusCommand {
    param([string]$Command,[string]$Description,[datetime]$Deadline)
    $budget=Get-GameStatusCommandBudget -Deadline $Deadline
    try {
        $response=Invoke-Android $Command -TimeoutSeconds $budget
        return $response
    }
    catch [System.Management.Automation.PipelineStoppedException] { throw }
    catch [OperationCanceledException] { throw }
    catch {
        throw (New-GameStatusReadError "Could not $Description. $($_.Exception.Message)" $_.Exception)
    }
}



















function Get-AppCrashPackagesFromWindows {
    param([string]$Windows, [string[]]$Packages)
    $found=New-Object 'System.Collections.Generic.List[string]'
    $focus=[regex]::Match($Windows,'(?m)^\s*mCurrentFocus=Window\{[^\r\n]*?Application Error:\s*(?<package>[A-Za-z][A-Za-z0-9_.]*)(?:[\s}:]|$)')
    if ($focus.Success -and $Packages -ccontains $focus.Groups['package'].Value) { $found.Add($focus.Groups['package'].Value) }
    $blocks=[regex]::Matches($Windows,'(?ms)^\s*Window #\d+\s+Window\{[^\r\n]*?Application Error:\s*(?<package>[A-Za-z][A-Za-z0-9_.]*)(?:[\s}:]|$)(?<body>.*?)(?=^\s*Window #\d+\s+Window\{|^\s*mGlobalConfiguration=|\z)')
    foreach ($block in $blocks) {
        $package=$block.Groups['package'].Value
        $body=$block.Groups['body'].Value
        if ($Packages -ccontains $package -and $body -match '\bmHasSurface=true\b' -and $body -match '(?m)^\s*isVisible=true\s*$' -and -not $found.Contains($package)) { $found.Add($package) }
    }
    return $found.ToArray()
}

function Get-FocusedAppCrashPackage {
    param([string]$Windows, [string[]]$Packages)
    $focus=[regex]::Match($Windows,'(?m)^\s*mCurrentFocus=Window\{[^\r\n]*?Application Error:\s*(?<package>[A-Za-z][A-Za-z0-9_.]*)(?:[\s}:]|$)')
    if ($focus.Success -and $Packages -ccontains $focus.Groups['package'].Value) { return $focus.Groups['package'].Value }
    return ''
}

function Dismiss-AndroidAppCrashDialog {
    param([string]$Package)
    $deadline=[datetime]::UtcNow.AddSeconds($Config.CommandTimeout)
    $attempts=[math]::Max(3,$Config.GamePackages.Count+1)
    for ($attempt=0; $attempt -lt $attempts; $attempt++) {
        $windows=Invoke-Android 'shell dumpsys -t 5 window windows' -TimeoutSeconds (Get-CommandBudget $deadline)
        if ($windows -notmatch 'WINDOW MANAGER WINDOWS|mCurrentFocus=' -or $windows -match 'DUMP TIMEOUT') { throw 'Cannot verify Android crash-dialog state yet.' }
        if (@(Get-AppCrashPackagesFromWindows -Windows $windows -Packages @($Package)) -cnotcontains $Package) {
            if($script:AppCrashVisible){$script:AppCrashVisible.Remove($Package)}
            Clear-ProcessCheckCache
            Write-FlowStatus "Android crash dialog for $Package is closed."
            return
        }
        $owner=Get-FocusedAppCrashPackage -Windows $windows -Packages $Config.GamePackages
        if (-not $owner) { throw "The crash dialog for $Package is visible but not focused. Waiting before trying Close app." }
        $screen=Get-ScreenXml -Deadline $deadline
        if ($null -eq $screen) { throw 'Cannot read Android crash-dialog controls yet.' }
        $button=$screen.SelectNodes('//node') | Where-Object {
            $_.GetAttribute('package') -eq 'android' -and $_.GetAttribute('resource-id') -eq 'android:id/aerr_close' -and $_.GetAttribute('enabled') -eq 'true'
        } | Select-Object -First 1
        if ($null -eq $button) { throw 'Android Close app control is not available yet.' }
        $bounds=[regex]::Match($button.GetAttribute('bounds'),'^\[(\d+),(\d+)\]\[(\d+),(\d+)\]$')
        if (-not $bounds.Success) { throw 'Android Close app control has no usable bounds.' }
        $left=[int]$bounds.Groups[1].Value; $top=[int]$bounds.Groups[2].Value
        $right=[int]$bounds.Groups[3].Value; $bottom=[int]$bounds.Groups[4].Value
        if ($right -le $left -or $bottom -le $top) { throw 'Android Close app control is not visible yet.' }
        
        
        $current=Invoke-Android 'shell dumpsys -t 5 window windows' -TimeoutSeconds (Get-CommandBudget $deadline)
        if ((Get-FocusedAppCrashPackage -Windows $current -Packages $Config.GamePackages) -cne $owner) { continue }
        $x=[int][math]::Floor(($left+$right)/2)
        $y=[int][math]::Floor(($top+$bottom)/2)
        Write-FlowStatus "Pressing Android Close app for $owner..."
        Invoke-Android "shell input tap $x $y" -TimeoutSeconds (Get-CommandBudget $deadline) | Out-Null
        Start-Sleep -Seconds 1
    }
    throw "Android crash dialog for $Package has not closed yet. Recovery will retry before reopening any app."
}

function Get-FocusedAndroidAnrOwner {
    param([string]$Windows)
    $focus=[regex]::Match($Windows,'(?m)^\s*mCurrentFocus=Window\{[^\r\n]*?Application Not Responding:\s*(?<owner>[^}\r\n]+)\}')
    if ($focus.Success) { return $focus.Groups['owner'].Value.Trim() }
    return ''
}

function Invoke-AndroidAnrWait {
    param($Screen=$null,[string]$Windows='',[datetime]$Deadline=[datetime]::UtcNow.AddSeconds($Config.CommandTimeout))
    if (-not $Windows) { $Windows=Invoke-Android 'shell dumpsys -t 5 window windows' -TimeoutSeconds (Get-CommandBudget $Deadline) }
    $owner=Get-FocusedAndroidAnrOwner -Windows $Windows
    if (-not $owner) { return $false }
    if ($null -eq $Screen) { $Screen=Get-ScreenXml -Deadline $Deadline -SkipAnr }
    if ($null -eq $Screen) { return $false }
    $button=$Screen.SelectNodes('//node')|Where-Object {
        $_.GetAttribute('package') -eq 'android' -and $_.GetAttribute('resource-id') -eq 'android:id/aerr_wait' -and $_.GetAttribute('enabled') -eq 'true'
    }|Select-Object -First 1
    if ($null -eq $button) { return $false }
    $bounds=[regex]::Match($button.GetAttribute('bounds'),'^\[(\d+),(\d+)\]\[(\d+),(\d+)\]$')
    if (-not $bounds.Success) { return $false }
    $left=[int]$bounds.Groups[1].Value;$top=[int]$bounds.Groups[2].Value;$right=[int]$bounds.Groups[3].Value;$bottom=[int]$bounds.Groups[4].Value
    if ($right -le $left -or $bottom -le $top) { return $false }
    $current=Invoke-Android 'shell dumpsys -t 5 window windows' -TimeoutSeconds (Get-CommandBudget $Deadline)
    if ((Get-FocusedAndroidAnrOwner -Windows $current) -cne $owner) { return $false }
    $x=[int][math]::Floor(($left+$right)/2);$y=[int][math]::Floor(($top+$bottom)/2)
    Write-FlowStatus "Android says $owner isn't responding. Pressing Wait..."
    Invoke-Android "shell input tap $x $y" -TimeoutSeconds (Get-CommandBudget $Deadline)|Out-Null
    Start-Sleep -Seconds 1
    return $true
}

function Reset-AppCrashTracking {
    $script:AppCrashBoot=0;$script:AppCrashCounts=@{};$script:AppCrashVisible=@{};$script:AppCrashRestartPending=$null
    $script:AppFailureLastAttempt=@{};$script:AppFailureLastReason=@{}
    $script:AppAttemptFailureCounts=@{};$script:AppAttemptReplacementPending=$null
    $script:AppCrashWindowCacheTicks=0;$script:AppCrashWindowCache=@()
}

function Sync-AppCrashBoot {
    param([long]$BootIdentity)
    if($BootIdentity -gt 0 -and $script:AppCrashBoot -ne $BootIdentity){
        $counts=$script:AppAttemptFailureCounts;$attempts=$script:AppFailureLastAttempt;$reasons=$script:AppFailureLastReason;$pending=$script:AppAttemptReplacementPending
        Reset-AppCrashTracking;$script:AppCrashBoot=$BootIdentity
        $script:AppAttemptFailureCounts=$counts;$script:AppFailureLastAttempt=$attempts;$script:AppFailureLastReason=$reasons;$script:AppAttemptReplacementPending=$pending
    }
}

function Reset-JoinedAppCrashCount {
    param([string]$Package=$Config.GamePackage)
    if($script:PendingInstanceRestoration -or $script:PendingEmulatorRestore -or $script:AppAttemptReplacementPending -ceq $Package -or $script:AppCrashRestartPending -ceq $Package){return}
    if($script:HybridApps -and $script:HybridApps.ContainsKey($Package) -and ($script:HybridApps[$Package].RecoveryPending -or $script:HybridApps[$Package].NeedsFreshJoin)){return}
    $previous=if($script:AppCrashCounts){[int]$script:AppCrashCounts[$Package]}else{0}
    $attempts=if($script:AppAttemptFailureCounts){[int]$script:AppAttemptFailureCounts[$Package]}else{0}
    if($script:AppCrashCounts){$script:AppCrashCounts.Remove($Package)}
    if($script:AppCrashVisible){$script:AppCrashVisible.Remove($Package)}
    if($script:AppFailureLastAttempt){$script:AppFailureLastAttempt.Remove($Package)}
    if($script:AppFailureLastReason){$script:AppFailureLastReason.Remove($Package)}
    if($script:AppAttemptFailureCounts){$script:AppAttemptFailureCounts.Remove($Package)}
    if($script:AppAttemptReplacementPending -ceq $Package){$script:AppAttemptReplacementPending=$null}
    if($script:HybridApps -and $script:HybridApps.ContainsKey($Package)){$script:HybridApps[$Package].AttemptId=$null}
    if($script:AppCrashRestartPending -ceq $Package){$script:AppCrashRestartPending=$null}
    if($previous -gt 0 -or $attempts -gt 0){
        $Config=$Config.Clone();$Config.GamePackage=$Package
        Write-FlowStatus "Joined successfully. Attempt and crash counts reset to 0." -Key Failure
    }
}

function Update-AppCrashObservations {
    param([string[]]$Packages)
    $Config=$Config.Clone()
    if(-not $script:AppCrashCounts){$script:AppCrashCounts=@{}}
    if(-not $script:AppCrashVisible){$script:AppCrashVisible=@{}}
    $limit=2;if($Config.AppCrashLimit){$limit=[int]$Config.AppCrashLimit}
    foreach($package in $Config.GamePackages){
        if($Packages -cnotcontains $package){$script:AppCrashVisible.Remove($package);continue}
        if(-not $script:AppCrashVisible[$package]){
            $script:AppCrashVisible[$package]=$true
            $count=1+[int]$script:AppCrashCounts[$package];$script:AppCrashCounts[$package]=$count
            $Config.GamePackage=$package
            Write-FlowStatus "Android crash $count/${limit}." -Key Crash
            if($count -ge $limit){$script:AppCrashRestartPending=$package}
            if($script:HybridApps -and $script:HybridApps.ContainsKey($package)){
                $app=$script:HybridApps[$package]
                $app.AttemptId=$null;$app.LinkSentUtc=$null;$app.OpenRequestUtc=$null;$app.JoiningUtc=$null
            }
        }
    }
}













function Get-LauncherSessionState {
    param([datetime]$Deadline=[datetime]::UtcNow.AddSeconds($Config.CommandTimeout),[switch]$RequireReady,[switch]$CheckStartupConnection,[switch]$UseWindowSnapshot,[AllowNull()][string]$WindowSnapshot)
    Assert-HybridRecoveryPrecedence
    try{
        if($UseWindowSnapshot){
            if(-not $WindowSnapshot){throw (New-GameStatusReadError 'Android app-window state is unavailable.')}
            $windows=$WindowSnapshot
        }else{$windows=Get-HybridWindowSnapshot -Deadline $Deadline}
    }
    catch [InvalidOperationException]{
        if(-not $_.Exception.Data['GameStatusReadFailed']){throw}
        $script:AppWindowSnapshotTicks=0
        if($script:HybridPresenceSamples){$script:HybridPresenceSamples.Remove($Config.GamePackage)}
        return (Publish-GameAppObservation 'Unknown')
    }
    $package=$Config.GamePackage
    $crashes=@(Get-AppCrashPackagesFromWindows $windows $Config.GamePackages)
    Sync-AppCrashBoot -BootIdentity ([long]$script:CurrentEmulatorInstance.ProcessId)
    Update-AppCrashObservations -Packages $crashes
    if($script:AppCrashRestartPending){Test-NoRootAppCrashLimit -Instance $script:CurrentEmulatorInstance}
    if($crashes -ccontains $package){return (Publish-GameAppObservation 'Crashed')}
    if((Get-FocusedAndroidAnrOwner -Windows $windows) -ceq $package){return (Publish-GameAppObservation 'NotResponding')}
    $pidMatch=[regex]::Match($windows,('(?m)^LAUNCHER_PID:'+ [regex]::Escape($package)+':([0-9 ]*)\r?$'))
    if(-not $pidMatch.Success){return (Publish-GameAppObservation 'Unknown')}
    $appProcessIds=$pidMatch.Groups[1].Value.Trim()
    if(-not $appProcessIds){return (Publish-GameAppObservation 'Closed')}
    $presentation=Convert-AppWindowsToPresentation $windows $package
    if($presentation.State -in @('Minimized','Background')){return (Publish-GameAppObservation 'Minimized')}
    if($presentation.State -ne 'Visible'){return (Publish-GameAppObservation 'Unknown')}
    if($script:PoolRole -ceq 'Monitor'){return 'Visible'}
    $presence=Get-HybridPresence -Package $package
    if($null -eq $script:HybridPresenceSamples){$script:HybridPresenceSamples=@{}}
    $script:HybridPresenceSamples[$package]=$presence
    if(-not $presence.Available){return (Publish-GameAppObservation 'Unknown')}
    if($presence.Type -eq 0){return (Publish-GameAppObservation 'Disconnected')}
    if($presence.Type -eq 1){return (Publish-GameAppObservation 'Home')}
    if($presence.Type -ne 2){return (Publish-GameAppObservation 'Unknown')}
    if(-not $RequireReady -or $script:PoolRole -eq 'Monitor'){return (Publish-GameAppObservation 'InGame')}
    $bounds=Get-HybridMarkerBounds $windows $package
    if(-not $bounds -or $bounds[2] -le 0 -or $bounds[3] -le 0){return (Publish-GameAppObservation 'Unknown')}
    try{$phase=Get-HybridMarkerPhase $bounds}
    catch [OperationCanceledException]{throw}
    catch{return (Publish-GameAppObservation 'Unknown')}
    if($phase -lt 0){return (Publish-GameAppObservation 'Joining')}
    Reset-JoinedAppCrashCount -Package $package
    return (Publish-GameAppObservation 'InGame')
}



function Clear-GameHomeLinkTimer {
    if ($null -ne $script:GameLinkSentAt) { $script:GameLinkSentAt.Remove($Config.GamePackage) }
}

function Get-LauncherSetupSessionState {param([datetime]$Deadline)return (Get-LauncherSessionState -Deadline $Deadline)}

function Wait-LauncherSessionState {
    param([int]$Seconds)
    $deadline = [datetime]::UtcNow.AddSeconds($Seconds)
    $state = 'Unknown'
    $readWarning=$false
    while ([datetime]::UtcNow -lt $deadline) {
        if($script:PoolRole -eq 'Setup'){Assert-PoolSetupTurn}
        try { $state = Get-LauncherSetupSessionState -Deadline $deadline }
        catch [InvalidOperationException] {
            if(-not $_.Exception.Data['GameStatusReadFailed']){throw}
            if(-not $readWarning){
                Write-FlowStatus "App status unavailable. Retrying within the ${Seconds}s timeout. $($_.Exception.Message)"
                $readWarning=$true
            }
            $remaining=($deadline-[datetime]::UtcNow).TotalSeconds
            if($remaining -gt 0){Wait-FlowPause ([int][math]::Min([math]::Max(1,$Config.PollInterval),[math]::Ceiling($remaining)))}
            continue
        }
        catch [TimeoutException] {
            if ($_.Exception.Data['GameHomeTimeout']) { throw }
            return $state
        }
        if($state -eq 'Minimized'){Restore-GameAppWindow -Deadline $deadline;continue}
        if ($state -in @('Home', 'InGame', 'Joining', 'Disconnected', 'Blocked', 'Crashed','Minimized')) { return $state }
        Start-Sleep -Seconds $Config.PollInterval
    }
    return $state
}

function Open-ServerLinkWithRetry {
    $androidLink=$Config.ServerLink.Replace("'",'%27');$attempt=0
    while($true){
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before sending the server link.')}
        Enter-EmulatorLoadingSlot;$attempt++;Start-HybridServerLinkAttempt $attempt
        Write-FlowStatus "Sending server link (attempt $attempt)..."
        if($null -ne $script:NextGameConnectionDialogProbe){$script:NextGameConnectionDialogProbe.Remove($Config.GamePackage)}
        $commandTimedOut=$false
        try{
            if($null -eq $script:GameLinkSentAt){$script:GameLinkSentAt=@{}}
            $script:GameLinkSentAt[$Config.GamePackage]=[datetime]::UtcNow
            $result=Invoke-Android "shell am start -W -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -d '$androidLink' -p $($Config.GamePackage)"
        }catch [TimeoutException]{$commandTimedOut=$true;$result=$_.Exception.Message}
        if(-not $commandTimedOut -and $result -match '(?im)^\s*Status:\s*ok\s*$' -and $result -notmatch '(?i)(Error:|Error type|Exception|unable to resolve)'){
            Complete-HybridServerLinkDispatch
            Write-FlowStatus 'Server link sent. Waiting for the game.'
            return 'LinkOpened'
        }
        if(-not $commandTimedOut -and $result -notmatch '(?im)^\s*Status:\s*timeout\s*$'){throw ('Android did not confirm that the server link opened: '+$result)}
        $session=Wait-LauncherSessionState -Seconds $Config.LauncherOpenTimeout
        if($session -in @('InGame','Joining')){
            Complete-HybridServerLinkDispatch
            Write-FlowStatus 'Link acknowledgement timed out, but the app is in game or joining. Keeping it open.'
            return $(if($session -eq 'InGame'){'AlreadyInGame'}else{'AlreadyJoining'})
        }
        if($session -eq 'Blocked'){throw 'Launcher reported an account/access/kick error. Automatic rejoining was stopped.'}
        if($session -notin @('Home','Disconnected')){throw 'Launcher game state could not be read after the timeout. The app was left open to avoid interrupting a possible game.'}
        Register-FlowStageTimeout -Stage Game -Reason 'Server-link dispatch timed out; the account is still outside a game.'
        if($Config.MaxServerLinkAttempts -gt 0 -and $attempt -ge $Config.MaxServerLinkAttempts){throw "Server link timed out after $attempt attempts."}
        Write-FlowStatus 'Server link timed out. Confirming the VPN before reopening the game app...'
        Ensure-SessionVpn
        Write-FlowStatus "VPN connected. Closing $($Config.GamePackage), then reopening and retrying..."
        Invoke-Ld -Arguments @('killapp','--index',"$InstanceIndex",'--packagename',$Config.GamePackage)|Out-Null
        Wait-FlowPause ([math]::Max(1,[int]$Config.LauncherRelaunchDelay))
        Clear-GameHomeLinkTimer
        if($script:HybridApps -and $script:HybridApps.ContainsKey($Config.GamePackage)){
            $app=$script:HybridApps[$Config.GamePackage];$app.AttemptId=[guid]::NewGuid().ToString('N');$app.OpenRequestUtc=[datetime]::UtcNow;$app.LinkSentUtc=$null;$app.JoiningUtc=$null
        }
        Invoke-Ld -Arguments @('runapp','--index',"$InstanceIndex",'--packagename',$Config.GamePackage)|Out-Null
        if(-not (Wait-AppForeground -Package $Config.GamePackage -Seconds $Config.LauncherOpenTimeout)){
            Register-FlowStageTimeout -Stage Game -Reason 'App reopening timed out after a server-link failure.'
            throw "$($Config.GamePackage) did not reopen within $($Config.LauncherOpenTimeout) seconds after the server-link timeout."
        }
        $session=Wait-LauncherSessionState -Seconds $Config.LauncherOpenTimeout
        if($session -in @('InGame','Joining')){
            Complete-HybridServerLinkDispatch
            Write-FlowStatus 'App reopened into a game or an active join. Keeping it open.'
            return $(if($session -eq 'InGame'){'AlreadyInGame'}else{'AlreadyJoining'})
        }
        if($session -ne 'Home'){throw 'Launcher reopened, but its Home/game state could not be confirmed. No duplicate link was sent.'}
    }
}



function Test-EmulatorResponsive {
    param($InstanceInfo = $null,[int]$TimeoutSeconds=10)
    try {
        if ($null -eq $InstanceInfo) { $InstanceInfo = Get-InstanceInfo -Id $InstanceIndex }
        if ($null -eq $InstanceInfo) { Set-EmulatorLiveObservation -EmulatorState Unknown;return $false }
        if ($InstanceInfo.ProcessId -le 0) { Set-EmulatorLiveObservation -EmulatorState Offline;return $false }
        $timeout = [math]::Max(10,[math]::Min($TimeoutSeconds,$Config.CommandTimeout))
        $reply = Invoke-Android 'shell dumpsys -t 3 activity activities' -TimeoutSeconds $timeout
        $responsive=$reply -notmatch '(?i)(DUMP TIMEOUT|device.*not found|device offline|cannot connect|error: closed)' -and $reply -match 'ACTIVITY MANAGER ACTIVITIES|mResumedActivity:|ResumedActivity:'
        Set-EmulatorLiveObservation -EmulatorState $(if($responsive){'Running'}else{'Unresponsive'})
        return $responsive
    }
    catch [System.Management.Automation.PipelineStoppedException] { throw }
    catch [OperationCanceledException] { throw }
    catch { Set-EmulatorLiveObservation -EmulatorState Unresponsive;return $false }
}















function Get-GameAppDataRoot {param($Settings=$Config)return (Get-DiskBackupRoot $Settings)}



function Initialize-GameAppDataStore {
    Assert-LauncherRenewalFinished $Config
    $null=Initialize-LauncherPiaGroups $Config -RequireSelection -CachedOnly
    Clear-DiskBackupNotice $Config
    $null=Get-LauncherPiaSavedAssignments $Config
    Apply-LauncherStartupLdConfig $Config
    try{Initialize-LauncherIdentityCache $Config}catch{Set-DiskBackupNotice @($_.Exception.GetBaseException().Message);throw}
    if($Config.LauncherVpnOnly){Ensure-LauncherMissingInstanceRecovery $Config;Write-Host 'VPN-only launch: new native backups are skipped.';return}

    Ensure-LauncherMissingInstanceRecovery $Config
    $ids=@(Get-SelectedLdPlayerIds $Config);$missing=@($ids|Where-Object{$entry=Get-DiskBackupEntry $Config ([int]$_);-not $entry -or (-not (Test-LauncherNativeBackup $entry))})

    if(-not $missing.Count){Write-Host 'Native instance backups are ready. Root stays OFF.';return}
    Write-Host 'Preparing native backups. Only instances needing a new backup will be closed.'
    $prepared=@{};$issues=[Collections.Generic.List[string]]::new()
    foreach($id in $ids){
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped during offline session preflight.')}
        if($missing -notcontains $id){continue}
        $path=Join-Path $Config.LdPlayerInstallPath "vms\leidian$id\data.vmdk"
        try{
            Close-LauncherBackupInstance $Config ([int]$id)
            $sourceLock=Lock-LauncherBackupSource $path
            try{
            Assert-LauncherBackupInstanceClosed $Config ([int]$id)
            $accounts=Read-OfflineBackupAccounts $path $Config.GamePackages $Config.RestoreStateDirectory
            foreach($problem in @($accounts.PackageIssues)){$issues.Add("LDPlayer $id : $problem")}
            foreach($package in $Config.GamePackages){if(@($accounts[$package].Missing).Count){$issues.Add("LDPlayer $id / $package : "+($accounts[$package].Missing -join ', '))}}
            $disk=[LauncherOfflineDisk]::new($path);try{foreach($package in $Config.GamePackages){foreach($name in @('prefs.xml','appStorage.json')){$bytes=$disk.TryRead('data/'+$package+'/'+(Get-LauncherSessionRelativePath $name));if($null -eq $bytes -and $name -eq 'prefs.xml'){$bytes=$disk.TryRead('data/'+$package+'/shared_prefs/pref.xml')};if($null -eq $bytes -or $bytes.Length -eq 0){$issues.Add("LDPlayer $id / $package : $name missing.")}}}}finally{$disk.Dispose()}
            $file=[IO.FileInfo]$path;$prepared[$id]=@{Sources=@{'data.vmdk'=$path};Accounts=$accounts;Length=$file.Length;Ticks=$file.LastWriteTimeUtc.Ticks}
            Assert-LauncherBackupInstanceClosed $Config ([int]$id)
            }finally{$sourceLock.Dispose()}
        }catch [OperationCanceledException]{throw}catch{$issues.Add("LDPlayer $id : session files could not be read. "+$_.Exception.GetBaseException().Message)}
    }
    if($issues.Count){Set-DiskBackupNotice $issues.ToArray();throw ('Session preflight failed; no new backups were created. '+($issues -join '; '))}
    foreach($id in $missing){Assert-LauncherBackupInstanceClosed $Config ([int]$id);$entry=$prepared[$id];$f=[IO.FileInfo]$entry.Sources['data.vmdk'];if($f.Length -ne $entry.Length -or $f.LastWriteTimeUtc.Ticks -ne $entry.Ticks){throw 'Source disk changed after preflight.'};Save-OfflineEmulatorBackup $Config $id $entry.Sources $entry.Accounts}
    $warning=Join-Path (Get-LauncherConfigRoot $Config.ConfigFilePath) 'backup-warning.json';if([IO.File]::Exists($warning)){[IO.File]::Delete($warning)}
    Write-Host 'Native instance backups are ready. Root stays OFF.'
}















































function Save-LoadedEmulatorAppData {param([int]$BootIdentity,[switch]$Force)return $true}






function Prepare-GameAppDataForOpening {param([string]$Package)if(Get-NoRootRootMode){throw 'App launches are blocked while root is enabled.'}}





































function Get-PendingInstanceRestorations {
    param($Settings)
    return @(Get-AllLauncherPendingInstanceRestorations $Settings|Where-Object{Test-LauncherServerGroupId $Settings ([int]$_.Id)})
}











function Write-ReplacementTextFile {
    param([string]$Path,[string]$Text,[string]$Parent)
    Assert-LauncherManagedPath $Path $Parent
    if([IO.File]::Exists($Path) -and [IO.File]::ReadAllText($Path) -ceq $Text){return}
    $temp=$Path+'.write.tmp';Assert-LauncherManagedPath $temp $Parent
    try{
        [IO.File]::WriteAllText($temp,$Text,[Text.UTF8Encoding]::new($false))
        Flush-ReplacementFile $temp
        if([IO.File]::Exists($Path)){[IO.File]::Replace($temp,$Path,[NullString]::Value)}else{[IO.File]::Move($temp,$Path)}
        if([IO.File]::ReadAllText($Path) -cne $Text){throw 'Replacement text file verification failed.'}
    }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
}

function Flush-ReplacementFile {
    param([string]$Path)
    $stream=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Write,[IO.FileShare]::Read)
    try{$stream.Flush($true)}finally{$stream.Dispose()}
}







function Assert-LauncherManagedPath {
    param([string]$Path,[string]$Parent)
    $full=[IO.Path]::GetFullPath($Path);$root=[IO.Path]::GetFullPath($Parent).TrimEnd('\')+'\'
    if(-not $full.StartsWith($root,[StringComparison]::OrdinalIgnoreCase)){throw 'Replacement path is outside its expected directory.'}
    $current=$full
    while($current -and ($current.StartsWith($root,[StringComparison]::OrdinalIgnoreCase) -or $current -ieq $root.TrimEnd('\'))){
        if((Test-Path -LiteralPath $current) -and ((Get-Item -LiteralPath $current).Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Instance restoration does not follow redirected directories or files.'}
        $current=[IO.Path]::GetDirectoryName($current)
    }
}































function Get-InstanceRestorationHostProcesses {
    param($Settings,[int]$OldId,$Previous=@(),$Inventory=$null)
    if($OldId -lt 0){throw 'Invalid emulator ID for process inspection.'}
    $install=[IO.Path]::GetFullPath($Settings.LdPlayerInstallPath).TrimEnd('\')+'\'
    if($null -eq $Inventory){$Inventory=Get-BootInventory $Settings}
    $nativeIds=@()
    if($Inventory.ContainsKey($OldId)){$row=$Inventory[$OldId];$nativeIds=@($row.ProcessId,$row.UiProcessId,$row.VmProcessId)|Where-Object{$_ -gt 0}}
    $foreignIds=@(foreach($id in $Inventory.Keys){if([int]$id -ne $OldId){$row=$Inventory[$id];@($row.ProcessId,$row.UiProcessId,$row.VmProcessId)|Where-Object{$_ -gt 0}}})
    $uuid='';$root=Join-Path $Settings.LdPlayerInstallPath "vms\leidian$OldId"
    foreach($name in @('leidian.vbox','leidian.vbox-prev','.joiner-recovered.vbox')){
        $path=Join-Path $root $name
        if([IO.File]::Exists($path)){
            try{$xml=[xml]::new();$xml.XmlResolver=$null;$xml.Load($path);$machine=$xml.SelectSingleNode('//*[local-name()="Machine"]');if($machine.name -ceq "leidian$OldId"){$uuid=$machine.uuid.Trim('{}');break}}catch{}
        }
    }
    $names=@('dnplayer.exe','ldplayer.exe','Ld9BoxHeadless.exe','LdVBoxHeadless.exe','VBoxHeadless.exe')
    $filter=($names|ForEach-Object{"Name='$_'"}) -join ' OR '
    try{$processes=@(Get-CimInstance -ClassName Win32_Process -Filter $filter -OperationTimeoutSec 5 -ErrorAction Stop)}
    catch{
        
        
        if(-not $script:ReplacementHostQueryWarning){Write-FlowStatus 'Windows process command lines are unavailable. Using only this instance''s native or previously verified process IDs.';$script:ReplacementHostQueryWarning=$true}
        $processes=@(foreach($knownId in @(@($nativeIds)+@($Previous|Where-Object{$_.SourceId -eq $OldId}|ForEach-Object{$_.ProcessId})|Where-Object{$_ -gt 0}|Sort-Object -Unique)){
            $known=Get-Process -Id $knownId -ErrorAction SilentlyContinue
            if($known){try{[pscustomobject]@{ProcessId=$knownId;Name=([IO.Path]::GetFileName($known.Path));ExecutablePath=$known.Path;CreationDate=$known.StartTime;CommandLine=''}}finally{$known.Dispose()}}
        })
    }
    foreach($process in $processes){
        $exe=[string]$process.ExecutablePath
        if(-not $exe -or $process.Name -notin $names -or -not [IO.Path]::GetFullPath($exe).StartsWith($install,[StringComparison]::OrdinalIgnoreCase) -or -not $process.CreationDate){continue}
        $processId=[int]$process.ProcessId;$command=[string]$process.CommandLine
        if($foreignIds -contains $processId){continue}
        if($command -match '(?i)(?:^|\s)--comment\s+"?leidian(\d+)"?(?=\s|$)' -and [int]$Matches[1] -ne $OldId){continue}
        if($process.Name -in @('dnplayer.exe','ldplayer.exe') -and $command -match '(?i)(?:^|\s)(?:--index[=\s]+|index=)"?(\d+)"?(?=\s|$)' -and [int]$Matches[1] -ne $OldId){continue}
        $live=Get-Process -Id $processId -ErrorAction SilentlyContinue
        if(-not $live){continue}
        try{
            $ticks=$live.StartTime.ToUniversalTime().Ticks
            if($live.Path -ine $exe -or [math]::Abs($ticks-$process.CreationDate.ToUniversalTime().Ticks) -gt 10000){continue}
        }finally{$live.Dispose()}
        $remembered=@($Previous|Where-Object{$_.SourceId -eq $OldId -and $_.ProcessId -eq $processId -and $_.StartTicks -eq $ticks -and $_.ExecutablePath -ieq $exe}).Count -gt 0
        $matchesName=$command -match ('(?i)(?:^|\s)--comment\s+"?leidian'+$OldId+'"?(?=\s|$)')
        $matchesIndex=$process.Name -in @('dnplayer.exe','ldplayer.exe') -and $command -match ('(?i)(?:^|\s)(?:--index[=\s]+|index=)"?'+$OldId+'"?(?=\s|$)')
        $matchesUuid=$uuid -match '^[a-f0-9-]{36}$' -and $command -match ('(?i)(?:^|\s)--startvm\s+"?\{?'+[regex]::Escape($uuid)+'\}?"?(?=\s|$)')
        if($nativeIds -contains $processId -or $remembered -or $matchesName -or $matchesIndex -or $matchesUuid){
            [pscustomobject]@{SourceId=$OldId;ProcessId=$processId;StartTicks=$ticks;ExecutablePath=$exe}
        }
    }
}

function Stop-InstanceRestorationHostProcess {
    param($Settings,[int]$OldId,$Record)
    if($OldId -le 0 -or $Record.SourceId -ne $OldId -or $Record.ProcessId -le 0){throw 'The lingering process does not belong to this old instance.'}
    $install=[IO.Path]::GetFullPath($Settings.LdPlayerInstallPath).TrimEnd('\')+'\'
    if(-not ([IO.Path]::GetFullPath($Record.ExecutablePath)).StartsWith($install,[StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetFileName($Record.ExecutablePath) -notin @('dnplayer.exe','ldplayer.exe','Ld9BoxHeadless.exe','LdVBoxHeadless.exe','VBoxHeadless.exe')){throw 'The lingering process is outside this LDPlayer installation.'}
    $process=Get-Process -Id $Record.ProcessId -ErrorAction SilentlyContinue
    if(-not $process){return}
    try{
        
        
        if($process.StartTime.ToUniversalTime().Ticks -ne $Record.StartTicks -or $process.Path -ine $Record.ExecutablePath){return}
        Write-FlowStatus "Stopping lingering LDPlayer $OldId process $($Record.ProcessId) before old-file cleanup..."
        $process.Kill();$null=$process.WaitForExit(1000)
    }finally{$process.Dispose()}
}

function Close-InstanceForRestoration {
    param([int]$OldId,$Settings=$Config,$Journal=$null,[string]$JournalPath='')
    if($OldId -le 0){throw 'Template 0 cannot be closed by instance restoration.'}
    $Config=$Settings;$InstanceIndex=$OldId
    $inventory=Get-BootInventory $Settings
    if($null -eq $inventory -or $inventory.Count -eq 0){throw 'Source shutdown is waiting for a usable LDPlayer inventory.'}
    $previous=if($Journal){@($Journal.SourceHostProcesses)}else{@()}
    $owned=@(Get-InstanceRestorationHostProcesses $Settings $OldId $previous $inventory)
    $running=$inventory.ContainsKey($OldId) -and ($inventory[$OldId].ProcessId -gt 0 -or $inventory[$OldId].AndroidStarted)
    if(-not $running -and $owned.Count -eq 0){return}
    if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before closing the replacement source.')}
    if($Journal -and $JournalPath){$Journal|Add-Member NoteProperty SourceHostProcesses $owned -Force;Write-TemplateStageManifest $JournalPath $Journal}
    Write-FlowStatus "Closing old emulator and its apps..."
    if($running){
        try{Close-AppsBeforeEmulatorRestart}
        catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch{
            if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped during replacement-source app shutdown.')}
            Write-FlowStatus ('Android app shutdown could not finish: '+$_.Exception.Message+'. Closing only the old emulator through LDPlayer.')
        }
    }else{Write-FlowStatus 'Android is already closed; waiting for its remaining host processes.'}
    if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before closing the old emulator.')}
    $quitError=''
    try{$null=Invoke-Ld -Arguments @('quit','--index',"$OldId")}
    catch{$quitError=$_.Exception.Message}
    $grace=[datetime]::UtcNow.AddSeconds(10);$deadline=$grace.AddSeconds(10);$forced=$false;$stopped=0
    while($stopped -lt 2){
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while waiting for the old emulator processes to exit.')}
        $inventory=Get-BootInventory $Settings
        if($null -eq $inventory -or $inventory.Count -eq 0){throw 'Source shutdown could not be confirmed because LDPlayer inventory is unavailable.'}
        $owned=@(Get-InstanceRestorationHostProcesses $Settings $OldId $owned $inventory)
        $running=$inventory.ContainsKey($OldId) -and ($inventory[$OldId].ProcessId -gt 0 -or $inventory[$OldId].AndroidStarted)
        if(-not $running -and $owned.Count -eq 0){$stopped++}else{$stopped=0}
        if($stopped -ge 2){break}
        if(-not $forced -and [datetime]::UtcNow -ge $grace){
            foreach($record in $owned){Stop-InstanceRestorationHostProcess $Settings $OldId $record}
            $forced=$true
        }
        if([datetime]::UtcNow -ge $deadline){throw "Old LDPlayer $OldId processes have not fully exited. No files were copied or deleted; this replacement will retry. $quitError"}
        Start-Sleep -Milliseconds 1000
    }
    Write-FlowStatus "Old emulator closed; its processes have exited."
}



function Invoke-WorkerWithInstanceRestoration {
    $Config=$Config.Clone();$InstanceIndex=[int]$InstanceIndex
    while($true){
        try{
            if($Config.LauncherVpnOnly){Assert-LauncherVpnOnlyInstanceRestorationSafe;$script:PendingInstanceRestoration=$false;$script:PendingRecoveryKind=$null;$script:PendingEmulatorRestore=$null}
            elseif((Read-PendingInstanceRestoration) -or $script:PendingInstanceRestoration){Assert-PoolSetupTurn;Invoke-InstanceRestoration}
            $action=Invoke-ResilientEmulatorFlow;if($script:PoolRole){return $action};return
        }catch [OperationCanceledException]{throw}
        catch{
            if(Resolve-HybridGameStatusReadFailure $_.Exception){continue}
            if($script:PoolRole){
                $package=[string]$_.Exception.Data['GamePackage'];if(-not $package){$package=$script:PoolActivePackage};if(-not $package){$package=$Config.GamePackage}
                $healthOnly=[bool]$_.Exception.Data['GameStatusReadFailed']
                if($script:PoolRole -eq 'Monitor'){if(Request-MonitorQuickRecovery -Package $package -Failure $_.Exception -HealthOnly:$healthOnly -EmulatorOnly:($script:RecoveryScope -in @('Startup','Packages','VPN'))){Assert-PoolSetupTurn};return 'Monitoring'}
                $script:PoolPendingRecovery=@{Package=$package;HealthOnly=$healthOnly;EmulatorOnly=($script:RecoveryScope -in @('Startup','Packages','VPN'))}
                if($script:PoolAppState -and -not $healthOnly){foreach($app in $script:PoolAppState.Apps){if($app.Config.GamePackage -ceq $package){$app.Ready=$false}}}
            }
            Write-WorkerRetryStatus -Failure $_.Exception -RetrySeconds $Config.RetryDelay -ReplacementActive:([bool]$script:PendingInstanceRestoration)
            Wait-FlowPause ([math]::Max(1,$Config.RetryDelay))
        }
    }
}



function Get-TemplateDiskDescriptor {
    param([string]$Path)
    $stream=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
    try{
        $reader=[IO.BinaryReader]::new($stream)
        if([Text.Encoding]::ASCII.GetString($reader.ReadBytes(4)) -cne 'KDMV'){throw 'Template disk is not a supported sparse VMDK.'}
        $stream.Position=28;$offset=$reader.ReadUInt64();$sectors=$reader.ReadUInt64()
        if($offset -gt 32768 -or $sectors -lt 1 -or $sectors -gt 256){throw 'Template disk descriptor bounds are unsupported.'}
        $stream.Position=[long]$offset*512;$raw=$reader.ReadBytes([int]$sectors*512)
        $text=[Text.Encoding]::ASCII.GetString($raw)
        if($text -notmatch '(?m)^createType="monolithicSparse"\s*$' -or $text -notmatch '(?m)^parentCID=ffffffff\s*$'){throw 'Differencing or multi-file disks cannot be used as the closed template.'}
        $image=[regex]::Matches($text,'(?m)^ddb\.uuid\.image\s*=\s*"(?<uuid>[^"\r\n]*)"')
        if($image.Count -gt 1){throw 'The disk contains duplicate image UUID entries.'}
        $uuid='';$kind='Unassigned'
        if($image.Count -eq 1 -and $image[0].Groups['uuid'].Value){
            $uuid=$image[0].Groups['uuid'].Value
            if($uuid -notmatch '^[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$'){throw 'The disk image UUID is malformed.'}
            $kind='VirtualBox'
        }else{
            $legacy=[regex]::Match($text,'(?m)^ddb\.uuid\s*=\s*"(?<uuid>[0-9a-fA-F -]+)"')
            if($legacy.Success){
                $hex=$legacy.Groups['uuid'].Value -replace '[ -]',''
                if($hex -notmatch '^[0-9a-fA-F]{32}$'){throw 'The VMware disk UUID is malformed.'}
                
                
                $uuid=$hex.Substring(0,8)+'-'+$hex.Substring(8,4)+'-'+$hex.Substring(12,4)+'-'+$hex.Substring(16,4)+'-'+$hex.Substring(20,12)
                $kind='VMware'
            }
        }
        return [pscustomobject]@{Offset=[long]$offset*512;Bytes=$raw;Text=$text;Uuid=$uuid;UuidKind=$kind}
    }finally{$stream.Dispose()}
}

function Get-TemplateTargetUuid {
    param([string]$SourceUuid,[int]$SourceIndex,[int]$TargetIndex)
    $value=$SourceUuid.Trim('{}')
    $sourceTail='0000'+$SourceIndex.ToString('x8')
    if($SourceIndex -lt 0 -or $TargetIndex -lt 0 -or $value -notmatch '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'){throw 'The VM/disk host UUID is invalid.'}
    if($value.Substring(24) -ine $sourceTail){
        
        
        $hash=[Security.Cryptography.SHA256]::Create()
        try{$hex=[BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($value.ToLowerInvariant()+'|'+$SourceIndex))).Replace('-','').ToLowerInvariant()}finally{$hash.Dispose()}
        $value=$hex.Substring(0,8)+'-'+$hex.Substring(8,4)+'-'+$hex.Substring(12,4)+'-'+$hex.Substring(16,4)+'-'+$sourceTail
    }
    return $value.Substring(0,24)+'0000'+$TargetIndex.ToString('x8')
}

function Set-TemplateDiskHostUuid {
    param([string]$Path,[string]$Uuid)
    if($Uuid -notmatch '^[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$'){throw 'The new disk host UUID is invalid.'}
    $descriptor=Get-TemplateDiskDescriptor -Path $Path
    if($descriptor.UuidKind -eq 'VirtualBox' -and $descriptor.Uuid -ieq $Uuid){return}
    $text=$descriptor.Text.TrimEnd([char]0)
    $pattern='(?m)(^ddb\.uuid\.image\s*=\s*")[^"\r\n]*("[^\r\n]*)'
    $count=[regex]::Matches($text,$pattern).Count
    if($count -gt 1){throw 'The disk has duplicate host image UUID entries.'}
    $replacement=if($count -eq 1){[regex]::Replace($text,$pattern,('${1}'+$Uuid+'${2}'))}else{$text.TrimEnd([char[]]"`r`n")+"`n"+'ddb.uuid.image = "'+$Uuid+'"'+"`n"}
    $encoded=[Text.Encoding]::ASCII.GetBytes($replacement)
    if($encoded.Length -gt $descriptor.Bytes.Length){throw 'There is insufficient reserved descriptor space to assign a host UUID. The disk was not changed.'}
    $bytes=New-Object byte[] $descriptor.Bytes.Length;$encoded.CopyTo($bytes,0)
    $stream=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try{$stream.Position=$descriptor.Offset;$stream.Write($bytes,0,$bytes.Length);$stream.Flush($true)}finally{$stream.Dispose()}
    if((Get-TemplateDiskDescriptor -Path $Path).Uuid -ine $Uuid){throw 'Copied disk UUID could not be verified.'}
}



function Write-TemplateStageManifest {
    param([string]$Path,$Manifest)
    $temporary=$Path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try{
        $stream=[IO.File]::Open($temporary,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        try{$bytes=[Text.UTF8Encoding]::new($false).GetBytes(($Manifest|ConvertTo-Json -Depth 8));$stream.Write($bytes,0,$bytes.Length);$stream.Flush($true)}finally{$stream.Dispose()}
        if(Test-Path -LiteralPath $Path){[IO.File]::Replace($temporary,$Path,[NullString]::Value)}else{[IO.File]::Move($temporary,$Path)}
    }finally{if(Test-Path -LiteralPath $temporary){[IO.File]::Delete($temporary)}}
}














function Resolve-LauncherRecoverySource {
    param($Settings,[string]$Directory,[switch]$CheckClosed)
    if($Directory){return (Join-Path $Directory 'backup')}
    return (Get-DiskBackupRoot $Settings)
}

function Get-LauncherTemplateFiles {
    param($Settings,[string]$Directory)
    $status=Get-LauncherTemplateFileStatus $Settings
    if($status.Missing.Count){throw $status.Message}
    return $status.Template
}













function Set-EmulatorRestoreRequired {
    param([string]$Reason)
    Request-InstanceRestoration -Reason $Reason
}

function Register-FlowStageTimeout {
    param([ValidateSet('Instance','Game')][string]$Stage,[string]$Reason='Game attempt timed out.')
    
    if($Stage -eq 'Game'){Register-GameAttemptFailure -Reason $Reason;return}
    if($Stage -eq 'Instance'){return}
    if(-not $Config.RestoreBackupPath){return}
    if($null -eq $script:FlowTimeoutCounts){$script:FlowTimeoutCounts=@{}}
    $key=$Stage
    if($Stage -eq 'Game'){$key+='|'+$Config.GamePackage}
    $limit=switch($Stage){'Instance'{$Config.InstanceOpenTimeoutLimit};'Game'{$Config.GameOpenTimeoutLimit}}
    if(-not $limit){return}
    $script:FlowTimeoutCounts[$key]=1+[int]$script:FlowTimeoutCounts[$key]
    Write-FlowStatus ("$Stage timeout $($script:FlowTimeoutCounts[$key])/$limit.")
    if($script:FlowTimeoutCounts[$key] -ge $limit){Set-EmulatorRestoreRequired -Reason ("$Stage reached its timeout limit ($limit).")}
}

function Reset-FlowStageTimeout {
    param([string]$Stage)
    if($null -eq $script:FlowTimeoutCounts){return}
    $key=$Stage;if($Stage -eq 'Game'){$key+='|'+$Config.GamePackage}
    $script:FlowTimeoutCounts.Remove($key)
}







function Reset-PackageCheckRecovery {
    $script:PackageCheckFailureCount=0
    $script:PackageCheckRecoveryCount=0
    $script:PackageCheckRestartPending=$false
}

function New-PackageCheckRestartError {
    $failure=[InvalidOperationException]::new('Package checks reached their failure limit. A new-instance restoration is pending.')
    $failure.Data['PackageCheckUnavailable']=$true
    $failure.Data['InstanceReplacementRequired']=$true
    return $failure
}



function Confirm-EmulatorStartupAdb {param([int]$BootIdentity) Confirm-NoRootAdb -BootIdentity $BootIdentity}





function Test-RestoreProcessAlive {
    param([int]$ProcessId,[long]$StartTicks=0)
    if($ProcessId -le 0){return $false}
    try{$process=Get-Process -Id $ProcessId -ErrorAction Stop;if($StartTicks -gt 0){return ($process.StartTime.ToUniversalTime().Ticks -eq $StartTicks)};return $true}catch{return $false}
}

function Get-RestoreQueueRecords {
    if(-not $Config.RestoreStateDirectory -or -not (Test-Path -LiteralPath $Config.RestoreStateDirectory)){return @()}
    $records=@()
    foreach($file in @(Get-ChildItem -LiteralPath $Config.RestoreStateDirectory -Filter 'restore-*.json' -File)){
        try{
            $record=ConvertFrom-Json ([IO.File]::ReadAllText($file.FullName))
            $record|Add-Member NoteProperty StatePath $file.FullName -Force
            $ownerAlive=Test-RestoreProcessAlive -ProcessId $record.WorkerPid -StartTicks $record.WorkerStartTicks
            $nativeAlive=Test-RestoreProcessAlive -ProcessId $record.NativePid -StartTicks $record.NativeStartTicks
            if($record.Phase -eq 'Restoring' -and $record.NativePid -gt 0 -and -not $nativeAlive -and -not $ownerAlive){Remove-Item -LiteralPath $file.FullName -Force -ErrorAction SilentlyContinue;continue}
            if(-not $ownerAlive -and -not $nativeAlive){
                if($record.Phase -eq 'Restoring' -and -not $record.NativePid){
                    
                    
                    try{
                        $possible=@(Get-CimInstance Win32_Process -ErrorAction Stop|Where-Object{$_.ExecutablePath -ieq $Config.LdConsolePath -and $_.CommandLine -match '(?i)\b(restore|remove)\b'})
                        if($possible.Count){$records+=$record;continue}
                    }catch{$records+=$record;continue}
                }
                Remove-Item -LiteralPath $file.FullName -Force -ErrorAction SilentlyContinue
                continue
            }
            $records+=$record
        }catch{
            
            throw 'Instance restoration queue could not be verified. Waiting without starting another replacement.'
        }
    }
    return $records
}

function Write-RestoreQueueRecord {
    param([string]$Path,$Record)
    $temporary=$Path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try{
        [IO.File]::WriteAllText($temporary,($Record|ConvertTo-Json -Compress))
        if(Test-Path -LiteralPath $Path){[IO.File]::Replace($temporary,$Path,[NullString]::Value)}else{[IO.File]::Move($temporary,$Path)}
    }finally{if(Test-Path -LiteralPath $temporary){Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue}}
}

function Enter-EmulatorRestoreSlot {
    if(-not (Test-Path -LiteralPath $Config.RestoreStateDirectory)){$null=New-Item -ItemType Directory -Path $Config.RestoreStateDirectory -Force}
    $token=[guid]::NewGuid().ToString('N')
    $path=Join-Path $Config.RestoreStateDirectory ("restore-$InstanceIndex-$token.json")
    $owner=Get-Process -Id $PID
    $record=@{InstanceId=$InstanceIndex;WorkerPid=$PID;WorkerStartTicks=$owner.StartTime.ToUniversalTime().Ticks;NativePid=0;NativeStartTicks=0;Phase='Waiting';RequestedTicks=[datetime]::UtcNow.Ticks}
    Write-RestoreQueueRecord -Path $path -Record $record
    $script:RestoreQueuePath=$path;$script:RestoreQueueRecord=$record
    $mutex=New-Object Threading.Mutex $false,$Config.RestoreMutexName
    try{
        while($true){
            if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before instance restoration.')}
            $held=$false
            try{
                try{$held=$mutex.WaitOne(1000)}catch [Threading.AbandonedMutexException]{$held=$true}
                if($held){
                    $all=@(Get-RestoreQueueRecords)
                    $active=@($all|Where-Object{$_.Phase -in @('Granted','Restoring')})
                    $activeIds=@($active|ForEach-Object{[int]$_.InstanceId})
                    $waiting=@($all|Where-Object{$_.Phase -eq 'Waiting' -and [int]$_.InstanceId -notin $activeIds}|Sort-Object InstanceId,RequestedTicks)
                    $limit=Get-InstanceRestorationLimit $Config
                    $free=[math]::Max(0,$limit-$active.Count)
                    $eligible=@($waiting|Select-Object -First $free)
                    if(@($eligible|Where-Object{$_.StatePath -ceq $path}).Count -gt 0){
                        $record.Phase='Granted';Write-RestoreQueueRecord -Path $path -Record $record
                        Write-FlowStatus "Recovery slot granted ($($active.Count+1)/$limit)." -Key ReplacementSlot -Emulator
                        return
                    }
                }
            }finally{if($held){$mutex.ReleaseMutex()}}
            Start-Sleep -Seconds 1
        }
    }finally{$mutex.Dispose()}
}

function Get-InstanceRestorationLimit {
    param($Settings=$Config)
    $value=$Settings.MaxRestoringInstances
    if(-not $value){$value=$Settings.MaxRestoringInstances}
    if(-not $value){$value=1}
    return [math]::Max(1,[int]$value)
}

function Exit-EmulatorRestoreSlot {
    if($script:RestoreQueueRecord -and (Test-RestoreProcessAlive -ProcessId $script:RestoreQueueRecord.NativePid -StartTicks $script:RestoreQueueRecord.NativeStartTicks)){return}
    if($script:RestoreQueuePath -and (Test-Path -LiteralPath $script:RestoreQueuePath)){Remove-Item -LiteralPath $script:RestoreQueuePath -Force -ErrorAction SilentlyContinue}
    $script:RestoreQueuePath=$null;$script:RestoreQueueRecord=$null
}



function Invoke-PendingEmulatorRestore {if($script:PendingEmulatorRestore){$script:PendingRecoveryReason=[string]$script:PendingEmulatorRestore;Invoke-InstanceRestoration}}
function Get-ActiveRestoreInstanceIds {
    return @((Get-RestoreQueueRecords)|Where-Object{$_.Phase -in @('Granted','Restoring')}|ForEach-Object{[int]$_.InstanceId})
}


function Get-LauncherRunPaths {
    param([string]$Directory)
    $directory=[IO.Path]::GetFullPath($Directory)
    $hash=[Security.Cryptography.SHA256]::Create()
    try {$digest=[BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($directory.ToLowerInvariant()))).Replace('-','')} finally {$hash.Dispose()}
    return @{MutexName=('Local\CodexJoinerRun-'+$digest.Substring(0,24));RecordPath=(Join-Path $directory 'launcher-running.json')}
}

function Test-LauncherRunning {
    param([string]$Directory)
    $paths=Get-LauncherRunPaths $Directory
    $mutex=$null; $held=$false
    try {
        try {$mutex=[Threading.Mutex]::OpenExisting($paths.MutexName)} catch [Threading.WaitHandleCannotBeOpenedException] {return $false}
        try {$held=$mutex.WaitOne(0)} catch [Threading.AbandonedMutexException] {$held=$true}
        return (-not $held)
    } finally {if($held){$mutex.ReleaseMutex()};if($mutex){$mutex.Dispose()}}
}

function Read-LauncherRunRecord {
    param([string]$Directory)
    $paths=Get-LauncherRunPaths $Directory
    try {
        $record=ConvertFrom-Json ([IO.File]::ReadAllText($paths.RecordPath))
        $runPath=[IO.Path]::GetFullPath([string]$record.RunDirectory)
        $tempRoot=[IO.Path]::GetFullPath([IO.Path]::GetTempPath())
        if (-not $runPath.StartsWith($tempRoot,[StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetFileName($runPath) -notmatch '^launcher-[0-9a-f]{32}$') {return $null}
        return [pscustomobject]@{RunDirectory=$runPath;StopFile=(Join-Path $runPath 'stop.request');ProcessId=[int]$record.ProcessId}
    } catch {return $null}
}

function Set-LauncherConfigValues {
    param([string]$Path,[hashtable]$Values,[switch]$Automatic,[switch]$ReplaceServerLinks)
    $hash=[Security.Cryptography.SHA256]::Create()
    try{$key=[BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes([IO.Path]::GetFullPath($Path).ToLowerInvariant()))).Replace('-','').Substring(0,24)}finally{$hash.Dispose()}
    $mutex=New-Object Threading.Mutex $false,('Local\LauncherSettings-'+$key);$held=$false
    try{
        try{$held=$mutex.WaitOne(30000)}catch [Threading.AbandonedMutexException]{$held=$true}
        if(-not $held){throw 'Settings are busy; the automatic update will retry.'}
        Write-LauncherConfigValues -Path $Path -Values $Values -Automatic:$Automatic -ReplaceServerLinks:$ReplaceServerLinks
    }finally{if($held){$mutex.ReleaseMutex()};$mutex.Dispose()}
}

function Write-LauncherConfigValues {
    param([string]$Path,[hashtable]$Values,[switch]$Automatic,[switch]$ReplaceServerLinks)
    if (-not $Automatic -and (Test-LauncherRunning -Directory (Get-LauncherConfigRoot $Path))) {throw 'Stop the tool before changing settings.'}
    $seen=@{}; $lines=New-Object 'System.Collections.Generic.List[string]'
    foreach ($line in [IO.File]::ReadAllLines($Path)) {
        if ($line -match '^\s*([^#;=]+)=(.*)$') {
            $name=ConvertTo-LauncherConfigKey $Matches[1].Trim()
            if($name -in @('CloudflareOpenTimeout','CloudflareConnectTimeout','CloudflarePollInterval','CloudflareRetryDelay','CloudflareTimeoutLimit','MaxCloudflareAttempts')){continue}
            if ($ReplaceServerLinks -and ($name -eq 'ServerLink' -or $name -match '^ServerLink\.[1-9][0-9]*$')) {continue}
            if ($Values.ContainsKey($name)) {
                $value=[string]$Values[$name]
                if ($value -match '[\r\n]') {throw 'Settings must have one value per line.'}
                $lines.Add($name+'='+$value); $seen[$name]=$true; continue
            }
        }
        $lines.Add($line)
    }
    foreach ($name in $Values.Keys) {if(-not $seen.ContainsKey($name)){$value=[string]$Values[$name];if($value -match '[\r\n]'){throw 'Settings must have one value per line.'};$lines.Add($name+'='+$value)}}
    $temporary=$Path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try {
        [IO.File]::WriteAllText($temporary,($lines -join "`r`n")+"`r`n",[Text.UTF8Encoding]::new($false))
        [IO.File]::Replace($temporary,$Path,[NullString]::Value)
    } finally {if(Test-Path -LiteralPath $temporary){Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue}}
}











function Test-FlowStopRequested {
    $path=$env:LAUNCHER_FLOW_STOP_FILE
    if ($Config -and $Config.StopFilePath) {$path=$Config.StopFilePath}
    return ($path -and (Test-Path -LiteralPath $path -PathType Leaf))
}






































function Request-MonitorQuickRecovery {
    param([string]$Package=$Config.GamePackage,$Failure,[switch]$HealthOnly,[switch]$EmulatorOnly,[switch]$EmulatorUnresponsive,[string]$Reason='')
    if($script:PoolRole -ne 'Monitor'){throw 'Monitor setup requests belong only to the monitor worker.'}
    if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Tool stopped before queuing setup.')}
    if($Failure -and $Failure.Data['InstanceInventoryUnavailable']){return $false}
    if($Failure -and $Failure.Data['GamePackage']){$Package=[string]$Failure.Data['GamePackage']}
    if($Config.GamePackages -cnotcontains $Package){$Package=$Config.GamePackage}
    if(-not $Reason){
        $Reason=if($EmulatorUnresponsive){'Android is not responding or its ADB command timed out'}elseif($EmulatorOnly){'Emulator recovery required before app setup'}elseif($HealthOnly){Get-LauncherCleanupAppReason $Package 'Unknown'}elseif($script:HybridApps -and $script:HybridApps[$Package].RecoveryReason){$Package+': '+$script:HybridApps[$Package].RecoveryReason}else{Get-LauncherCleanupAppReason $Package ''}
    }
    $script:PoolPendingRecovery=@{Package=$Package;EmulatorOnly=([bool]$EmulatorOnly -or [bool]$EmulatorUnresponsive);HealthOnly=[bool]$HealthOnly}
    if($script:PoolAppState){foreach($app in $script:PoolAppState.Apps){if($EmulatorUnresponsive -or $app.Config.GamePackage -ceq $Package){$app.Ready=$false}}}
    Request-LauncherMonitorCleanup -Package $Package -Emulator:($EmulatorUnresponsive -or $EmulatorOnly) -AlreadyClosed:([bool]($Failure -and $Failure.Data['AppAlreadyClosed'])) -Reason $Reason
    return $true
}



function Invoke-ResilientEmulatorFlow {
    if($Config.LauncherVpnOnly){return (Invoke-LauncherVpnOnlyFlow)}
    $base=$Config;$instance=Get-NoRootInstance
    if($script:PoolRole -eq 'Monitor'){
        if(-not $instance -or $instance.ProcessId -le 0 -or -not $instance.AndroidStarted){Request-HybridMonitorSetup 'Emulator is closed or Android startup is incomplete.'}
        if($script:NoRootReadyBoot -ne $instance.ProcessId){Request-HybridMonitorSetup 'Startup/ADB validation is needed for the current emulator process.'}
        if(Get-NoRootRootMode){Request-HybridMonitorSetup 'Root must be turned off before normal game operation.'}
        if(Test-PoolScheduledRestartDue $instance){Request-HybridMonitorSetup 'Scheduled emulator restart is due.'}
    }else{
        if($instance -and (Test-PoolScheduledRestartDue $instance)){Close-NoRootManagedInstance}
        Start-SelectedEmulator
        $instance=Get-NoRootInstance;$script:NoRootReadyBoot=$instance.ProcessId;$script:CurrentEmulatorInstance=$instance
    }
    $script:CurrentEmulatorInstance=$instance
    $apps=Get-HybridAppState $instance
    Test-NoRootAppCrashLimit -Instance $instance
    Assert-HybridRecoveryPrecedence
    if($script:PoolRole -ne 'Monitor'){
        $script:RecoveryScope='VPN';Ensure-SessionVpn;$script:RecoveryScope='Game'
        if($script:PoolPendingRecovery){$pending=$script:PoolPendingRecovery;if($apps.ContainsKey([string]$pending.Package)){$apps[[string]$pending.Package].Ready=$false};$script:PoolPendingRecovery=$null}
    }
    if($script:PoolRole -ceq 'Monitor'){return (Invoke-LauncherMonitorAppCheck $instance $apps)}
    $groupSetup=[bool]$base.LauncherServerGroup -and $script:PoolRole -eq 'Setup'
    try{
        do{
        foreach($package in $base.GamePackages){
            $Config=$base.Clone();$Config.GamePackage=$package;$Config.LauncherPackage=$package;$script:PoolActivePackage=$package
            $app=$apps[$package];$watch=[Diagnostics.Stopwatch]::StartNew()
            if($groupSetup -and $app.Ready){continue}
            Open-HybridAppOnFirstSetup $package $app
            while($true){
                if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped during game checks.')}
                Test-NoRootAppCrashLimit -Instance $instance
                Assert-HybridRecoveryPrecedence
                if($app.RecoveryPending){
                    if($script:PoolRole -eq 'Monitor'){Assert-PoolSetupTurn}
                    if(-not $app.RecoveryCloseCompleted){Reset-HybridAppForRecovery $package $app ([string]$app.RecoveryReason)}
                    Open-HybridAppForSetup $package $app
                }
                $waitingForJoin=$script:PoolRole -eq 'Setup' -and $null -ne $app.LinkSentUtc
                $state=Get-LauncherSessionState -RequireReady:$waitingForJoin
                if($state -eq 'InGame' -and $app.NeedsFreshJoin -and -not $app.LinkSentUtc){
                    if($script:PoolRole -eq 'Monitor'){Assert-PoolSetupTurn}
                    if(-not $Config.ServerLink){throw 'No server link is assigned to this emulator.'}
                    Enter-EmulatorLoadingSlot
                    if(-not $app.AttemptId){$app.AttemptId=[guid]::NewGuid().ToString('N')}
                    $app.LinkSentUtc=[datetime]::UtcNow;$app.JoiningUtc=$null
                    Write-FlowStatus 'Recovery completed. Sending the server link for a fresh local join confirmation.' -Key RecoveryJoin
                    $null=Open-ServerLinkWithRetry
                    $state='Joining'
                }
                if($state -cne $app.LastState){
                    $label=switch($state){'InGame'{'In game'};'Minimized'{'Hidden'};'NotResponding'{'Not responding'};default{$state}}
                    if($state -notin @('Unknown','Minimized','Closed')){Write-FlowStatus "Status: $label." -Key Status}
                    $app.LastState=$state
                }
                Update-LauncherEarlyDisconnectState $package $state
                Assert-LauncherEarlyDisconnectRestoration
                if($state -in @('Unknown','Minimized','Closed')){
                    $confirmation=Confirm-HybridUnavailableAppState $state $package $app
                    if($confirmation -eq 'Waiting'){if($groupSetup){break};continue}
                    if($confirmation -eq 'Recovered'){$state='Closed'}
                }else{
                    $app.RecoveryCheckUtc=$null
                }
                if($state -eq 'InGame'){$app.NeedsFreshJoin=$false;Reset-JoinedAppCrashCount -Package $package;$app.Ready=$true;$app.LinkSentUtc=$null;$app.JoiningUtc=$null;$app.OpenRequestUtc=$null;$app.NegativeCount=0;Reset-FlowStageTimeout -Stage Game;break}
                    if($state -in @('Closed','Minimized','Crashed','NotResponding')){
                        if($script:PoolRole -eq 'Monitor'){Reset-HybridAppForRecovery $package $app "App is $state."}
                        if($state -eq 'Crashed'){Dismiss-AndroidAppCrashDialog -Package $package;$script:AppWindowSnapshotTicks=0;$script:NoRootCrashCheckTicks=0}
                        $openTimeout=60;if($Config.LauncherOpenTimeout){$openTimeout=$Config.LauncherOpenTimeout}
                        if($app.OpenRequestUtc -and ([datetime]::UtcNow-$app.OpenRequestUtc).TotalSeconds -ge $openTimeout){
                            Register-FlowStageTimeout -Stage Game -Reason 'App opening timed out.'
                            Reset-HybridAppForRecovery $package $app 'The game app did not become visible before its opening timeout.'
                            $watch.Restart()
                        }
                        if(-not $app.OpenRequestUtc -or $state -eq 'Crashed'){
                            if($state -eq 'NotResponding'){Invoke-Ld -Arguments @('killapp','--index',"$InstanceIndex",'--packagename',$package)|Out-Null}
                            Open-HybridAppForSetup $package $app
                        }
                    }elseif($state -in @('Home','Disconnected')){
                        $app.OpenRequestUtc=$null
                        $sample=$script:HybridPresenceSamples[$package]
                        if($sample.SampleTicks -ne $app.LastNegativeTicks){$app.LastNegativeTicks=$sample.SampleTicks;$app.NegativeCount++}
                        if($script:PoolRole -eq 'Monitor'){
                            if(-not $app.Ready -or $app.NegativeCount -ge 2){Reset-HybridAppForRecovery $package $app 'Presence confirmed the account is outside a game.'}
                            break
                        }
                        if($state -eq 'Home'){
                            if(-not $app.LinkSentUtc){
                                if(-not $Config.ServerLink){throw 'No server link is assigned to this emulator.'}
                                Enter-EmulatorLoadingSlot
                                if(-not $app.AttemptId){$app.AttemptId=[guid]::NewGuid().ToString('N')}
                                $app.LinkSentUtc=[datetime]::UtcNow;$app.JoiningUtc=$null
                                $null=Open-ServerLinkWithRetry
                            }elseif(([datetime]::UtcNow-$app.LinkSentUtc).TotalSeconds -ge $Config.GameHomeTimeout){
                                Register-FlowStageTimeout -Stage Game -Reason 'Server link did not start a game before the Home timeout.'
                                Reset-HybridAppForRecovery $package $app 'Home persisted past the server-link timeout.'
                                $watch.Restart()
                            }
                        }elseif($app.NegativeCount -ge 2){
                            $openTimeout=60;if($Config.LauncherOpenTimeout){$openTimeout=$Config.LauncherOpenTimeout}
                            if(-not $app.OpenedUtc -or ([datetime]::UtcNow-$app.OpenedUtc).TotalSeconds -ge $openTimeout){Reset-HybridAppForRecovery $package $app 'Presence confirmed the account is offline.';$watch.Restart()}
                        }
                    }elseif($state -eq 'Joining'){
                        $app.OpenRequestUtc=$null
                        $app.NegativeCount=0
                        if(-not $app.JoiningUtc){$app.JoiningUtc=[datetime]::UtcNow}
                        if($script:PoolRole -eq 'Monitor'){Assert-PoolSetupTurn}
                        if(([datetime]::UtcNow-$app.JoiningUtc).TotalSeconds -ge $Config.GameJoinTimeout){
                            Register-FlowStageTimeout -Stage Game -Reason 'Game join timed out; readiness marker was not found.'
                            Reset-HybridAppForRecovery $package $app 'The local readiness marker was not found before the join timeout.'
                            $watch.Restart()
                        }
                    }
                if($script:PoolRole -eq 'Monitor'){break}
                if($groupSetup){break}
                Wait-FlowPause ([math]::Max(1,$Config.PollInterval))
            }
        }
        if($groupSetup -and @($base.GamePackages|Where-Object{-not $apps[$_].Ready}).Count){Wait-FlowPause ([math]::Max(1,$base.PollInterval))}
        }while($groupSetup -and @($base.GamePackages|Where-Object{-not $apps[$_].Ready}).Count)
        if($script:PoolRole -ne 'Monitor'){
            Set-BootRequestPhase Finished
            Write-FlowStatus 'Both apps are in game. Setup slot released.'
        }
        return 'Monitoring'
    }finally{$script:HybridCapture=$null;$Config=$base}
}


























function Invoke-StartupRepairPolicy {if($Config.LauncherVpnOnly){Write-Host 'VPN only: connect PIA; reopen closed emulators; retry VPN until connected.';return};Write-Host 'Offline backups ready. Root OFF; Roblox endpoint and join marker enabled.'}



function Assert-PoolSetupTurn {
    if($script:PoolRole -and (Test-FlowStopRequested)){throw [OperationCanceledException]::new('Tool stopped before the next setup operation.')}
    if($script:PoolRole -eq 'Setup' -and $PoolWorkerControl -and $PoolWorkerControl.RetireRequested){
        $signal=[OperationCanceledException]::new('Setup worker stopped for the running-count limit. This emulator remains queued for its next turn.')
        $signal.Data['PoolNeedsSetup']=$true;$signal.Data['PoolWorkerRetired']=$true
        throw $signal
    }
    if($script:PoolRole -cne 'Monitor'){return}
    $signal=[OperationCanceledException]::new('This emulator needs a loading slot; the monitor is returning it to the setup queue.')
    $signal.Data['PoolNeedsSetup']=$true
    throw $signal
}

function Test-PoolScheduledRestartDue {
    param($InstanceInfo)
    if(-not $Config.AutoRestartHours -or -not $InstanceInfo -or $InstanceInfo.ProcessId -le 0){return $false}
    if($script:EmulatorUptimeProcessId -ne $InstanceInfo.ProcessId){
        $script:EmulatorUptimeProcessId=$InstanceInfo.ProcessId;$script:EmulatorUptimeSince=[datetime]::UtcNow
        try{$script:EmulatorUptimeSince=(Get-Process -Id $InstanceInfo.ProcessId -ErrorAction Stop).StartTime.ToUniversalTime()}catch{}
    }
    return ([datetime]::UtcNow-$script:EmulatorUptimeSince).TotalHours -ge $Config.AutoRestartHours
}

function Invoke-PoolInstanceTurn {
    param($Record,[ValidateSet('Monitor','Setup')][string]$Role,$Settings,[string[]]$StateNames)
    foreach($name in $StateNames){Set-Variable -Scope Script -Name $name -Value $null}
    foreach($name in $Record.State.Keys){Set-Variable -Scope Script -Name $name -Value $Record.State[$name]}
    $script:PoolRole=$Role
    
    $PoolWorkerControl=$Record
    $Config=$Record.Config.Clone();$Config.LdPlayerIds=@($Settings.LdPlayerIds)
    $InstanceIndex=[int]$Record.Id;$UiDumpPath='/sdcard/launcher-flow.xml'
    $LaunchStateFile=$Settings.PoolLaunchStateFile;$LaunchMutexName=$Settings.PoolLaunchMutexName
    try{
        if($Role -eq 'Monitor' -and (Read-LauncherPiaCaptureRequest)){Request-HybridMonitorSetup 'Saving the current connected VPN location is pending.'}
        if($Role -eq 'Setup'){
            if(Complete-HybridHealthySetup $Record){return 'Monitoring'}
            Enter-EmulatorLoadingSlot
            Reset-HybridAppRecoveryTimers
        }
        if($Role -eq 'Monitor' -and (Test-EmulatorPoolReplacementQueued $Record)){Assert-PoolSetupTurn}
        $status=Invoke-WorkerWithInstanceRestoration
        if($status -in @('WaitingForData','Monitoring')){return [string]$status}
        return 'Monitoring'
    }catch [OperationCanceledException]{
        if($Role -eq 'Monitor' -and $_.Exception.Data['LdCommandTimedOut']){
            $null=Request-MonitorQuickRecovery -Package $Config.GamePackage -EmulatorUnresponsive
            return 'NeedsSetup'
        }
        if($_.Exception.Data['PoolWorkerRetired'] -or $_.Exception.Data['DynamicLaunchDeferred']){
            if($script:BootRequestRecord.Phase -in @('Waiting','SettingUp')){Set-BootRequestPhase Failed}
            Write-FlowStatus $_.Exception.Message
        }
        if($_.Exception.Data['PoolSetupCompleted']){return 'Monitoring'}
        if($_.Exception.Data['PoolNeedsSetup']){return 'NeedsSetup'}
        throw
    }finally{
        if($script:PoolReplacementConfig){$Record.Config=$script:PoolReplacementConfig}
        $saved=@{}
        foreach($name in $StateNames){$saved[$name]=Get-Variable -Scope Script -Name $name -ValueOnly -ErrorAction SilentlyContinue}
        $Record.State=$saved
        foreach($name in $StateNames){Set-Variable -Scope Script -Name $name -Value $null}
        $Config=$null;$script:PoolRole=$null
    }
}

function New-EmulatorPoolRunspace {
    param([string]$Definitions,[string]$Role,[int]$Number)
    $runspace=[Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
    $runspace.ApartmentState='STA';$runspace.ThreadOptions='ReuseThread';$runspace.Open()
    $initializer=[Management.Automation.PowerShell]::Create();$initializer.Runspace=$runspace
    try{
        $null=$initializer.AddScript((' $ErrorActionPreference="Stop";'+"`n"+$Definitions),$false)
        $null=$initializer.Invoke()
        if($initializer.HadErrors){throw ('Worker initialization failed: '+$initializer.Streams.Error[0].Exception.Message)}
        return @{Runspace=$runspace;Role=$Role;Number=$Number;Task=$null;Record=$null;Handle=$null;ErrorSeen=$false;NextWorkCheck=[datetime]::MinValue}
    }catch{$runspace.Dispose();throw}
    finally{$initializer.Dispose()}
}

function Test-EmulatorPoolWorkDue {
    param($Worker,[datetime]$Now=[datetime]::UtcNow)
    if($Worker.Task -or $Worker.NextWorkCheck -gt $Now){return $false}
    $Worker.NextWorkCheck=$Now.AddSeconds(3)
    return $true
}

function Wait-EmulatorPoolWork {
    param($Workers,[switch]$EndpointPending)
    if(@($Workers|Where-Object{$_.Task}).Count){Start-Sleep -Milliseconds 100;return}
    
    
    $deadline=[datetime]::UtcNow.AddSeconds(3)
    $endpoint=Get-LauncherEndpointSnapshot
    if($EndpointPending -or $endpoint.InFlight -or [long]$endpoint.NextRequestTicks -gt 0){
        $milliseconds=1000
        if($endpoint.InFlight){$milliseconds=100}
        elseif([long]$endpoint.NextRequestTicks -gt [datetime]::UtcNow.Ticks){$milliseconds=[math]::Max(1,[math]::Min(1000,[math]::Ceiling(([long]$endpoint.NextRequestTicks-[datetime]::UtcNow.Ticks)/[double][timespan]::TicksPerMillisecond)))}
        $endpointDeadline=[datetime]::UtcNow.AddMilliseconds($milliseconds)
        if($endpointDeadline -lt $deadline){$deadline=$endpointDeadline}
    }
    while([datetime]::UtcNow -lt $deadline){
        if(Test-FlowStopRequested){return}
        Start-Sleep -Milliseconds 100
    }
}

function Start-EmulatorPoolTurn {
    param($Worker,$Record,$Settings)
    if($Worker.Task -or $Record.BusyRole -or $Record.CleanupRequest){throw 'An emulator is already owned by a worker.'}
    if(-not $Record.LaunchOwner){$Record.LaunchOwner=[guid]::NewGuid().ToString('N')}
    $Worker.StopReason=$null
    
    
    $Worker.NextWorkCheck=[datetime]::MinValue
    $Record.RetireRequested=$false
    $Record.BusyRole=$Worker.Role
    $task=[Management.Automation.PowerShell]::Create();$task.Runspace=$Worker.Runspace
    try{
        $null=$task.AddScript('param($Record,$Role,$Settings,$StateNames) Invoke-PoolInstanceTurn $Record $Role $Settings $StateNames',$false).AddArgument($Record).AddArgument($Worker.Role).AddArgument($Settings).AddArgument($Settings.PoolStateNames)
        $Worker.Record=$Record;$Worker.Task=$task;$Worker.ErrorSeen=$false
        $Worker.Handle=$task.BeginInvoke()
    }catch{$Record.BusyRole='';$Worker.Record=$null;$Worker.Task=$null;$Worker.Handle=$null;$task.Dispose();throw}
}

function Write-EmulatorPoolTurnMessages {
    param($Worker)
    if(-not $Worker.Task){return}
    foreach($entry in @($Worker.Task.Streams.Information.ReadAll())){
        if($entry.MessageData){Write-Host ([string]$entry.MessageData)}
    }
    foreach($entry in @($Worker.Task.Streams.Warning.ReadAll())){Write-Host ([string]$entry.Message)}
    foreach($entry in @($Worker.Task.Streams.Error.ReadAll())){
        $Worker.ErrorSeen=$true
        if(-not $Worker.StopReason -and -not (Test-FlowStopRequested)){Write-Host ("[LDPlayer $($Worker.Record.Id)] Worker turn will retry: "+$entry.Exception.Message)}
    }
}

function Complete-EmulatorPoolTurn {
    param($Worker,$Settings)
    if($Worker.Role -ceq 'Cleanup'){return (Complete-LauncherMonitorCleanup $Worker $Settings)}
    if(-not $Worker.Task -or -not $Worker.Handle.IsCompleted){return $false}
    $record=$Worker.Record;$status='NeedsSetup'
    try{
        $values=@($Worker.Task.EndInvoke($Worker.Handle))
        Write-EmulatorPoolTurnMessages $Worker
        if(-not $Worker.ErrorSeen){
            $statuses=@($values|ForEach-Object{[string]$_}|Where-Object{$_ -in @('NeedsSetup','Monitoring','WaitingForData')})
            if($statuses.Count){$status=$statuses[-1]}
            elseif(-not $Worker.StopReason -and -not (Test-FlowStopRequested)){Write-Host "[LDPlayer $($record.Id)] Worker returned no completed turn; setup will retry."}
        }
    }catch{
        if(-not $Worker.StopReason -and -not (Test-FlowStopRequested)){Write-Host ("[LDPlayer $($record.Id)] Worker turn will retry: "+$_.Exception.Message)}
    }finally{
        $record.Status=$status;$record.BusyRole=''
        if($status -in @('Monitoring')){$record.StartupReplacementPriority=$false}
        $delay=[math]::Max(1,[int]$Settings.GameCheckInterval)
        if($status -eq 'NeedsSetup'){$delay=[math]::Max(1,[int]$Settings.RetryDelay)}
        $record.NextCheckAt=[datetime]::UtcNow.AddSeconds($delay)
        $Worker.Task.Dispose();$Worker.Task=$null;$Worker.Handle=$null;$Worker.Record=$null
    }
    return $true
}



function Sync-EmulatorPoolCapacity {
    param($Workers,[int]$Capacity,[string]$Definitions)
    $setup=@($Workers|Where-Object{$_.Role -eq 'Setup'})
    $keep=@($setup|Sort-Object @{Expression={if($_.Task){0}else{1}}},@{Expression={[int]$_.Number}}|Select-Object -First $Capacity)
    foreach($worker in $setup){
        if($keep -contains $worker){
            $worker.Retiring=$false;if($worker.Record){$worker.Record.RetireRequested=$false};continue
        }
        if($worker.Task){
            if(-not $worker.Retiring){Write-Host "Setup worker $($worker.Number) is stopping at its next safe step. Its emulator remains queued."}
            $worker.Retiring=$true;$worker.Record.RetireRequested=$true
        }else{
            $worker.Runspace.Close();$worker.Runspace.Dispose();$null=$Workers.Remove($worker)
            Write-Host "Idle setup worker $($worker.Number) stopped for the current loading limit."
        }
    }
    $needed=[math]::Max(0,$Capacity-@($Workers|Where-Object{$_.Role -eq 'Setup' -and -not $_.Retiring}).Count)
    $number=1
    while($needed -gt 0){
        if(-not @($Workers|Where-Object{$_.Role -eq 'Setup' -and $_.Number -eq $number}).Count){
            $Workers.Add((New-EmulatorPoolRunspace $Definitions 'Setup' $number));Write-Host "Setup worker $number started.";$needed--
        }
        $number++
    }
}



function Set-EmulatorLiveObservation {
    param([string]$EmulatorState,[string]$AppState,[string]$Package=$Config.GamePackage,[switch]$ResetApps)
    
    
    if($script:PoolRole -notin @('Monitor','Setup') -or -not $PoolWorkerControl){return}
    try{
        $previous=$PoolWorkerControl.LiveStatus
        if($previous.InstanceId -ne $InstanceIndex){$previous=$null}
        $packages=@($Config.GamePackages);if(-not $packages.Count -or -not $packages[0]){$packages=@($Config.GamePackage)}
        $apps=@(foreach($name in $packages){
            if(-not $name){continue}
            $state='Pending'
            if(-not $ResetApps -and $previous){$old=@($previous.Apps|Where-Object{$_.Package -ceq $name})|Select-Object -First 1;if($old){$state=[string]$old.State}}
            if($AppState -and $name -ceq $Package){$state=switch($AppState){'Minimized'{'Hidden'};'Background'{'Hidden'};default{$AppState}}}
            @{Package=[string]$name;State=$state}
        })
        $boot=if($EmulatorState){$EmulatorState}elseif($previous.EmulatorState){[string]$previous.EmulatorState}else{'Checking'}
        $PoolWorkerControl.LiveStatus=@{InstanceId=[int]$InstanceIndex;EmulatorState=$boot;Apps=$apps}
    }catch{} 
}

function Publish-GameAppObservation {
    param([string]$State)
    Set-EmulatorLiveObservation -AppState $State -Package $Config.GamePackage
    return $State
}

function Get-EmulatorLiveStatusModel {
    param($Record,[switch]$Stopped)
    if($Stopped){return @{Id=[int]$Record.Id;Status='Monitoring stopped'}}
    if($Record.RestorationBlocked){return @{Id=[int]$Record.Id;Status='Restoration needs attention'}}
    if($Record.BusyRole -ceq 'Cleanup'){return @{Id=[int]$Record.Id;Status='Closing for recovery'}}
    $snapshot=$Record.LiveStatus
    if($snapshot.InstanceId -ne $Record.Id){$snapshot=$null}
    $boot=[string]$snapshot.EmulatorState;$apps=@($snapshot.Apps)
    $summary=switch($boot){
        'VpnReady'{'VPN ready'};'Offline'{'Offline'};'Unresponsive'{'Unresponsive'};'Starting'{'Starting'};'Restarting'{'Restarting'};'Replacing'{'Replacing instance'};'InstanceRestoring'{'Restoring instance'};'CloseRequested'{'Emulator close requested'};'Unknown'{'Status unavailable'};'DataMaintenance'{'App-data maintenance (root on)'};'RootOffReady'{'App data ready; root off'}
        default{
            $observed=@($apps|Where-Object{$null -ne $_ -and $_.Package})
            if($observed.Count -gt 0 -and @($observed|Where-Object{$_.State -ne 'InGame'}).Count -eq 0){'InGame'}
            elseif(-not $observed.Count -or @($observed|Where-Object{$_.State -ne 'Pending'}).Count -eq 0){'Checking'}
            else{
                $parts=@();$index=0
                foreach($app in $observed){
                    $label=if($index -lt 26){'App '+[char](65+$index)}else{'App '+($index+1)};$index++
                    if($app.State -eq 'InGame'){continue}
                    $state=switch($app.State){'Pending'{'checking'};'Unknown'{'status unavailable'};'Hidden'{'hidden'};'CloseRequested'{'close requested'};'Login'{'waiting for login'};'Blocked'{'account/access error'};'StartupConnectionFailed'{'connection error'};default{([string]$app.State).ToLowerInvariant()}}
                    $parts+=$label+' '+$state
                }
                $parts -join ', '
            }
        }
    }
    $queued=$Record.Status -eq 'NeedsSetup' -and $Record.BusyRole -ne 'Setup'
    if($queued){$summary=if($summary -eq 'Checking'){'Queued for setup'}else{$summary+' (queued)'}}
    elseif($Record.BusyRole -eq 'Setup'){$summary=if($summary -eq 'Checking'){'Setting up'}elseif($summary -in @('Starting','Restarting','Replacing','Replacing instance','Restoring instance')){$summary}else{$summary+' (setup)'}}
    return @{Id=[int]$Record.Id;Status=[string]$summary}
}

function Publish-EmulatorWorkerStatus {
    param($Workers,$State,[switch]$Stopped,$Settings=$Config,$Records=@())
    if(-not $State.Path){return}
    if(-not $Stopped -and $State.NextPublish -gt [datetime]::UtcNow){return}
    $State.NextPublish=[datetime]::UtcNow.AddMilliseconds(200)
    $models=@(foreach($worker in $Workers){
        $id=if(-not $Stopped -and $worker.Task -and $worker.Record){[int]$worker.Record.Id}else{$null}
        @{Role=[string]$worker.Role;Number=[int]$worker.Number;InstanceId=$id;Retiring=[bool]$worker.Retiring;Restoring=([bool](-not $Stopped -and $worker.Task -and $worker.Record -and $worker.Record.ActiveRestoration))}
    })
    
     
    $emulators=@()
    try{$emulators=@(foreach($record in @($Records|Sort-Object {[int]$_.Id})){Get-EmulatorLiveStatusModel $record -Stopped:$Stopped})}
    catch{} 
    $document=@{Version=1;Workers=$models;Emulators=$emulators;Endpoint=(Get-LauncherEndpointSnapshot)}
    $fingerprint=ConvertTo-Json -InputObject $document -Depth 5 -Compress
    if($State.Fingerprint -ceq $fingerprint){return}
    try{
        Write-TemplateStageManifest $State.Path $document
        $State.Fingerprint=$fingerprint;$State.ErrorReported=$false
    }catch{
        if(-not $State.ErrorReported){Write-Host 'Live worker status could not be published. Emulator workers will continue.';$State.ErrorReported=$true}
    }
}

function Invoke-FixedEmulatorWorkerPool {
    param($Settings,[string]$FunctionDefinitions,[string]$StateFile,[string]$MutexName,[object[]]$Assignments)
    $Config=$Settings
    $count=[int](Get-LoadingLimitPolicy $Settings).WorkerCapacity
    $dynamic=[bool](Get-LoadingLimitPolicy $Settings).Dynamic
    $desiredCapacity=if($dynamic){0}else{$count}
    $records=New-Object 'System.Collections.Generic.List[object]'
    foreach($assignment in @($Assignments|Sort-Object {[int]$_.InstanceId})){
        $workerSettings=$Settings.Clone();$workerSettings.ServerLink=$assignment.ServerLink
        $record=@{Id=[int]$assignment.InstanceId;Config=$workerSettings;State=@{};Status='NeedsMonitor';BusyRole='';NextCheckAt=[datetime]::MinValue;Proxy=[pscustomobject]@{Name="LDPlayer-$($assignment.InstanceId)"}}
        $records.Add($record)
    }
    if(-not $records.Count){return @()}
    Initialize-EmulatorPoolReplacementPriority $records $Settings
    $Settings.PoolLaunchStateFile=$StateFile;$Settings.PoolLaunchMutexName=$MutexName
    $scheduler=New-BootScheduler -Settings $Settings -StateFile $StateFile
    $layoutState=@{NextAttempt=[datetime]::MinValue}
    $workers=New-Object 'System.Collections.Generic.List[object]'
    $workerStatus=@{Path=$(if($StateFile){Join-Path ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($StateFile))) 'worker-status.json'}else{''});Fingerprint='';NextPublish=[datetime]::MinValue;ErrorReported=$false}
    $cleanupDefinitions=foreach($name in (Get-LauncherMonitorCleanupFunctionNames)){'function '+$name+" {`n"+(Get-Command $name -CommandType Function).Definition+"`n}"}
    $cleanupDefinitions=$cleanupDefinitions -join "`n"
    $lastMonitorId=-1
    $thresholdWaitId=-1
    try{
        $workers.Add((New-EmulatorPoolRunspace $FunctionDefinitions 'Monitor' 0))
        Sync-EmulatorPoolCapacity $workers $desiredCapacity $FunctionDefinitions
        Write-Host "Monitoring $($records.Count) emulators. Setup workers follow the loading limit."
        while($true){
            foreach($worker in $workers){Write-EmulatorPoolTurnMessages $worker;$null=Complete-EmulatorPoolTurn $worker $Settings}
            Sync-LauncherMonitorCleanup $workers $records $Settings $cleanupDefinitions
            
            if(Test-FlowStopRequested){
                $activeRestoreIds=@()
                try{$activeRestoreIds=@(Get-ActiveRestoreInstanceIds)}catch{Write-Host 'Waiting to verify active instance restorations before stopping...';Start-Sleep -Milliseconds 500;continue}
                foreach($worker in $workers){
                    if($worker.Task -and $worker.Record.Id -notin $activeRestoreIds -and -not $worker.Handle.IsCompleted){
                        $worker.StopReason='Tool stopped';try{$worker.Task.Stop()}catch{}
                    }
                }
                if(@($workers|Where-Object{$_.Task -and -not $_.Handle.IsCompleted}).Count -eq 0){break}
                Start-Sleep -Milliseconds 200;continue
            }
            
            try{Update-EmulatorWindowLayout -Settings $Settings -State $layoutState}catch{Write-Host ('Automatic arrangement did not finish. Use Arrange windows to retry. '+$_.Exception.Message)}
            Sync-EmulatorPoolReplacementPriority $records $scheduler
            try{Update-BootScheduler -Scheduler $scheduler -AliveIds @($records|ForEach-Object{[int]$_.Id})}
            catch [System.Management.Automation.PipelineStoppedException]{throw}
            catch [OperationCanceledException]{throw}
            catch{Write-Host ('Emulator setup queue will retry: '+$_.Exception.Message)}
            
            
            $endpointReady=Update-LauncherEndpointChecks $Settings
            if($endpointReady){Sync-LauncherEndpointCleanup $workers $records $Settings $scheduler.Inventory}
            Sync-LauncherMonitorCleanup $workers $records $Settings $cleanupDefinitions
            $dispatchLimit=$count
            if($scheduler.ContainsKey('CurrentLimit')){$dispatchLimit=if($null -eq $scheduler.CurrentLimit){0}else{[math]::Min($count,[int]$scheduler.CurrentLimit)}}
            
            
            $launchGate=@{Busy=$false;Owner=''}
            if($dynamic){
                try{$launchGate=Update-DynamicLaunchGate $scheduler $records.ToArray()}
                catch{Write-Host ('New emulator starts are waiting: '+$_.Exception.Message);$launchGate=@{Busy=$true;Owner=''}}
            }
            if($dispatchLimit -gt 0){
                if(-not $dynamic){$desiredCapacity=$dispatchLimit}
                elseif($desiredCapacity -gt $dispatchLimit){$desiredCapacity=$dispatchLimit}
                elseif($desiredCapacity -lt $dispatchLimit){
                    $idle=@($workers|Where-Object{$_.Role -eq 'Setup' -and -not $_.Task -and -not $_.Retiring}).Count
                    $demand=@(Get-EmulatorPoolSetupCandidates $records $scheduler $launchGate).Count
                    
                    
                    if($demand -gt 0 -and $idle -eq 0){$desiredCapacity++}
                }
            }
            Sync-EmulatorPoolCapacity $workers $desiredCapacity $FunctionDefinitions
            $setupBusy=@($workers|Where-Object{$_.Role -eq 'Setup' -and $_.Task}).Count
            foreach($worker in @($workers|Where-Object{$_.Role -eq 'Setup' -and -not $_.Task -and -not $_.Retiring})){
                if($setupBusy -ge $dispatchLimit){break}

                if(-not (Test-EmulatorPoolWorkDue $worker)){continue}
                $eligible=@(Get-EmulatorPoolSetupCandidates $records $scheduler $(if($dynamic){$launchGate}else{@{Busy=$false;Owner=''}}))

                $candidate=$null
                $pendingRunningIds=@(if($dynamic -and $scheduler.Inventory){foreach($pending in $records){$row=$scheduler.Inventory[[int]$pending.Id];if($pending.Status -eq 'NeedsSetup' -and $row -and ($row.ProcessId -gt 0 -or $row.AndroidStarted)){[int]$pending.Id}}})
                $loadingIds=@(@($scheduler.Active.Keys)+@($workers|Where-Object{$_.Role -eq 'Setup' -and $_.Task}|ForEach-Object{$_.Record.Id})+$pendingRunningIds|ForEach-Object{[int]$_}|Sort-Object -Unique)
                foreach($next in $eligible){
                    $otherLoads=$loadingIds.Count
                    if($loadingIds -contains [int]$next.Id){$otherLoads--}
                    if($dynamic -and -not (Test-EmulatorPoolReplacementQueued $next) -and (Test-ThresholdLaunchWait $Settings $scheduler.Inventory ([int]$next.Id) $otherLoads)){
                        if($thresholdWaitId -lt 0){Write-Host "LDPlayer $($next.Id) waiting: all $((Get-LoadingLimitPolicy $Settings $scheduler.Inventory).HighLimit) slots for crossing the running threshold are busy.";$thresholdWaitId=[int]$next.Id}
                        continue
                    }
                    $candidate=$next;break
                }
                if(-not $candidate){break}
                if($dynamic -and (Test-EmulatorPoolNeedsLaunchReservation $candidate $scheduler)){
                    $row=if($scheduler.Inventory){$scheduler.Inventory[[int]$candidate.Id]}else{$null}
                    $reserve=if(-not $row -or $row.ProcessId -le 0){$candidate}else{$null}
                    try{$launchGate=Update-DynamicLaunchGate $scheduler $records.ToArray() $reserve}catch{Write-Host ('Emulator launch reservation will retry: '+$_.Exception.Message);break}
                    if($launchGate.Busy -or ($launchGate.Owner -and $launchGate.Owner -cne $candidate.LaunchOwner)){break}
                }
                Start-EmulatorPoolTurn $worker $candidate $Settings
                $thresholdWaitId=-1
                $setupBusy++
                if($dynamic -and $launchGate.Owner){break}
            }
            $monitor=$workers[0]
            Write-EmulatorPoolTurnMessages $monitor;$null=Complete-EmulatorPoolTurn $monitor $Settings
            Sync-LauncherMonitorCleanup $workers $records $Settings $cleanupDefinitions
            if(-not $monitor.Task -and (Test-EmulatorPoolWorkDue $monitor)){
                $eligible=@(Get-EmulatorPoolMonitorCandidates $records)
                $candidate=Select-EmulatorPoolMonitorCandidate $eligible $lastMonitorId
                if(-not $candidate){$candidate=$eligible|Select-Object -First 1}
                if($candidate){$lastMonitorId=[int]$candidate.Id;Start-EmulatorPoolTurn $monitor $candidate $Settings}
            }
            Publish-EmulatorWorkerStatus -Workers $workers -State $workerStatus -Settings $Settings -Records $records.ToArray()
            Wait-EmulatorPoolWork $workers -EndpointPending:(-not $endpointReady)
        }
        foreach($worker in $workers){Write-EmulatorPoolTurnMessages $worker;$null=Complete-EmulatorPoolTurn $worker $Settings}
        return @($records|ForEach-Object{[pscustomobject]@{InstanceId=[int]$_.Id;Succeeded=$true;Action='MonitorStopped'}})
    }finally{
        foreach($worker in $workers){
            if($worker.Task){
                
                
                $diskActive=$false
                try{$diskActive=$worker.Record.Id -in @(Get-ActiveRestoreInstanceIds)}catch{$diskActive=$true}
                if($diskActive){while(-not $worker.Handle.IsCompleted){Write-EmulatorPoolTurnMessages $worker;Start-Sleep -Milliseconds 500}}
                elseif(-not $worker.Handle.IsCompleted){$worker.StopReason='Controller shutdown';try{$worker.Task.Stop()}catch{}}
                $null=Complete-EmulatorPoolTurn $worker $Settings
            }
            $worker.Runspace.Close();$worker.Runspace.Dispose()
        }
        Publish-EmulatorWorkerStatus -Workers $workers -State $workerStatus -Stopped
    }
}


function Invoke-SelectedEmulators {
    param($Settings,[string]$FunctionDefinitions,[string]$StateFile,[string]$MutexName)
    $Settings.LdPlayerIds=@(Get-SelectedLdPlayerIds -Settings $Settings)
    if(-not $Settings.LdPlayerIds.Count){Write-Host 'No LDPlayer instances remain after applying the exclusions.';return @()}
    $assignments=@(Get-EmulatorServerAssignments -Settings $Settings)
    $Settings.LdPlayerIds=@($assignments|ForEach-Object{$_.InstanceId})
    $Settings.WindowLayoutDirectory=Join-Path ([IO.Path]::GetDirectoryName($StateFile)) 'window-layout'
    $Settings.ReplacementHandoffDirectory=Join-Path ([IO.Path]::GetDirectoryName($StateFile)) 'replacement-handoffs'
    $null=[IO.Directory]::CreateDirectory($Settings.WindowLayoutDirectory)
    $null=[IO.Directory]::CreateDirectory($Settings.ReplacementHandoffDirectory)
    
    
    $Settings.PoolStateNames=@([regex]::Matches($FunctionDefinitions,'\$script:([A-Za-z][A-Za-z0-9_]*)')|ForEach-Object{$_.Groups[1].Value}|Where-Object{$_ -notin @('Ui','PoolRole')}|Sort-Object -Unique)
    return Invoke-FixedEmulatorWorkerPool $Settings $FunctionDefinitions $StateFile $MutexName $assignments
}

function Read-LauncherUiConfig {
    param([string]$Path)
    Update-LauncherConfigFormat $Path
    $values=[ordered]@{}
    $capturedDefaults=Get-LauncherDefaultConfigValues
    foreach($key in $capturedDefaults.Keys){$values[$key]=$capturedDefaults[$key]}
    foreach($line in [IO.File]::ReadAllLines($Path)) {
        if($line -match '^\s*([^#;=]+)=(.*)$') {$key=ConvertTo-LauncherConfigKey $Matches[1].Trim();if($key -notin @('CloudflareOpenTimeout','CloudflareConnectTimeout','CloudflarePollInterval','CloudflareRetryDelay','CloudflareTimeoutLimit','MaxCloudflareAttempts')){$values[$key]=$Matches[2].Trim()}}
    }
    return $values
}

function Get-LauncherUiRuntimeSettings {
    param([string]$Directory)
    $values=Read-LauncherUiConfig ((Get-LauncherConfigPath $Directory))
    $packages=@(if($values.GamePackages){$values.GamePackages -split ','|ForEach-Object{$_.Trim()}}elseif($values.GamePackage){$values.GamePackage}else{'local.deltalite.a'})
    return @{ConfigFilePath=((Get-LauncherConfigPath $Directory));GamePackages=$packages;GamePackage=$packages[0];CommandTimeout=30}
}

function Set-LauncherUiProperty {
    param($Control,[string]$Name,$Value)
    if($null -ne $Control -and -not [object]::Equals($Control.$Name,$Value)){$Control.$Name=$Value}
}

function Enable-LauncherGridBuffering {
    param($Grid)
    
    
    try {
        $property=[Windows.Forms.Control].GetProperty('DoubleBuffered',[Reflection.BindingFlags]'Instance,NonPublic')
        if($property){$property.SetValue($Grid,$true,$null)}
    }catch{}
}

function Write-LauncherUiStartupError {
    param($Failure)
    $message=$Failure.Exception.Message
    $details="launcher UI startup failed`r`nTime: $([datetime]::Now.ToString('s'))`r`nPowerShell: $($PSVersionTable.PSVersion)`r`n.NET: $([Environment]::Version)`r`nError: $message`r`nLocation: $($Failure.ScriptStackTrace)`r`n"
    
    
    [Console]::Error.WriteLine($details)
    $directory=[IO.Path]::GetDirectoryName($env:LAUNCHER_FLOW_FILE)
    $fallback=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Launcher'
    foreach($folder in @($directory,$fallback)){
        try {
            if(-not $folder){continue}
            $null=[IO.Directory]::CreateDirectory($folder)
            $path=Join-Path $folder 'launcher-ui-error.log'
            [IO.File]::WriteAllText($path,$details,[Text.UTF8Encoding]::new($false))
            return $path
        }catch{}
    }
    return ''
}

function Add-LauncherUiLog {
    param([string]$Text)
    if(-not $Text){return}
    if($Ui.LogArchiveWriter){
        try{$Ui.LogArchiveWriter.Write($Text);$Ui.LogArchiveWriter.Flush()}catch{$Ui.LogArchiveError=$true}
    }
    Initialize-LauncherLogUiNative
    if(-not $Ui.LogFilter){$Ui.LogFilter=[LauncherLiveLogFilter]::new()}
    $Text=$Ui.LogFilter.Filter($Text)
    if(-not $Text){return}
    Initialize-LauncherLogSelection
    $visible=$Ui.LogSelection.Append($Text)
    Update-LauncherLogSelectionControl
    if($visible){[LauncherLogView]::Append($Ui.Log,$visible)}
}

function Copy-LauncherUiText {
    param([string]$Text)
    if(-not $Text){throw 'There are no logs to copy yet.'}
    [Windows.Forms.Clipboard]::SetText($Text,[Windows.Forms.TextDataFormat]::UnicodeText)
}

function Copy-LauncherUiLiveLog {
    if($Ui.OutputSink){Add-LauncherUiLog ($Ui.OutputSink.Drain())}
    if($Ui.LogArchiveError){throw 'The full live-log archive could not be written. Copy the visible text instead.'}
    $text=$Ui.Log.Text
    if($Ui.LogArchiveWriter){
        $Ui.LogArchiveWriter.Flush()
        $reader=[IO.StreamReader]::new([IO.File]::Open($Ui.LogArchivePath,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite),[Text.Encoding]::UTF8)
        try{$text=$reader.ReadToEnd()}finally{$reader.Dispose()}
    }
    Copy-LauncherUiText $text
    Set-LauncherUiProperty $Ui.LogCopyStatus Text 'Copied all live logs.'
}

function Get-LauncherRuntimeSettings {
    param([string]$ConfigPath)
    $values=Read-LauncherUiConfig $ConfigPath
    $settings=Get-LauncherUiRuntimeSettings ((Get-LauncherConfigRoot $ConfigPath))
    $folder=$values.LdPlayerInstallPath
    if(-not $folder -and $values.LdConsolePath){$folder=[IO.Path]::GetDirectoryName($values.LdConsolePath)}
    if(-not $folder){$folder='C:\LDPlayer\LDPlayer9'}
    $folder=[Environment]::ExpandEnvironmentVariables($folder.Trim('"'))
    foreach($name in @('ldconsole.exe','dnconsole.exe')){
        $candidate=Join-Path $folder $name
        if(Test-Path -LiteralPath $candidate -PathType Leaf){$settings.LdConsolePath=$candidate;break}
    }
    if(-not $settings.LdConsolePath){throw 'Check the LDPlayer installation folder in Settings.'}
    $settings.MinCheckDelay=1
    $delay=0;if([int]::TryParse([string]$values.MinCheckDelay,[ref]$delay) -and $delay -ge 1){$settings.MinCheckDelay=$delay}
    foreach($package in $settings.GamePackages){if($package -notmatch '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$'){throw 'The configured game package name is invalid.'}}
    $settings.UniversalAdbInterval=Get-UniversalAdbInterval $values
    $settings.PollInterval=$settings.UniversalAdbInterval;$settings.MinCheckDelay=$settings.UniversalAdbInterval
    return $settings
}





function Invoke-LauncherForceCloseProcesses {
    param([string]$Directory)
    $paths=Get-LauncherRunPaths $Directory
    $mutex=[Threading.Mutex]::new($false,$paths.MutexName);$held=$false
    try{
        try{$held=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$held=$true}
        if(-not $held){throw 'Automation is still running. Wait for Stop to finish, then try Force close again.'}
        $names=@('dnplayer','ld9boxheadless','ld9BoxSVC','adb');$stopped=@{};$failures=@{};$live=@()
        for($attempt=1;$attempt -le 5;$attempt++){
            foreach($process in @(Get-Process -Name $names -ErrorAction SilentlyContinue)){
                $processId=0;$processName=''
                try{
                    $processId=[int]$process.Id;$processName=[string]$process.ProcessName
                    if($processName -notin $names -or $process.HasExited){continue}
                    Stop-Process -InputObject $process -Force -ErrorAction Stop
                    $stopped[$processId]=$true
                    $null=$process.WaitForExit(100)
                }catch{if($processId -gt 0 -and $processName -in $names){$failures[$processId]=$processName+'.exe (PID '+$processId+'): '+$_.Exception.GetBaseException().Message}}
                finally{try{$process.Dispose()}catch{}}
            }
            $live=@(foreach($process in @(Get-Process -Name $names -ErrorAction SilentlyContinue)){
                $processId=0;$processName=''
                try{
                    $processId=[int]$process.Id;$processName=[string]$process.ProcessName
                    if($processName -in $names -and -not $process.HasExited){@{Name=$processName+'.exe';Id=$processId}}
                }catch{if($processId -gt 0 -and $processName -in $names){@{Name=$processName+'.exe';Id=$processId};$failures[$processId]='Could not confirm exit of '+$processName+'.exe (PID '+$processId+'): '+$_.Exception.GetBaseException().Message}}
                finally{try{$process.Dispose()}catch{}}
            })
            if(-not $live.Count){break}
            if($attempt -lt 5){Start-Sleep -Milliseconds 400}
        }
        $remainingIds=@($live|ForEach-Object{[int]$_.Id})
        return @{StoppedCount=@($stopped.Keys|Where-Object{[int]$_ -notin $remainingIds}).Count;Remaining=$live;Errors=@(foreach($entry in $live){if($failures.ContainsKey([int]$entry.Id)){$failures[[int]$entry.Id]}})}
    }finally{if($held){$mutex.ReleaseMutex()};$mutex.Dispose()}
}

function Close-AppsBeforeManualShutdown {
    $packages=@(@($Config.GamePackages)|Select-Object -Unique)
    foreach($package in $packages){if($package -notmatch '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$'){throw 'Invalid app package in the shutdown settings.'}}
    foreach($package in $packages){
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Instance shutdown cancelled before the next app close.')}
        Write-FlowStatus "Closing $package using LDPlayer killapp, as in regular app recovery..."
        try{
            $reply=Invoke-Ld -Arguments @('killapp','--index',"$InstanceIndex",'--packagename',$package)
            if($reply -match '(?i)(device.*not found|device offline|cannot connect|error: closed|no devices/emulators found)'){throw [TimeoutException]::new('ADB was unavailable during app closure.')}
        }catch [OperationCanceledException]{throw}
        catch{
            if($_.Exception -is [TimeoutException] -or $_.Exception.Message -match '(?i)(device.*not found|device offline|cannot connect|error: closed|no devices/emulators found)'){$_.Exception.Data['ManualShutdownAdbUnavailable']=$true}
            throw
        }
    }
    if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Instance shutdown cancelled after app closure.')}
    try{
        $result=Invoke-Android 'shell sh -c ''sync && echo LAUNCHER_SHUTDOWN_SYNC_OK'''
        if($result.Trim() -cne 'LAUNCHER_SHUTDOWN_SYNC_OK'){throw 'ADB did not confirm disk sync.'}
    }catch{
        $failure=[InvalidOperationException]::new('ADB did not respond during shutdown sync. Closing this instance immediately.', $_.Exception)
        $failure.Data['ManualShutdownAdbUnavailable']=$true;throw $failure
    }
    Write-FlowStatus 'Game apps and VPN closed. Disk synced.'
    
}

function Get-LauncherShutdownWorkerFunctionNames {return @('Assert-PoolSetupTurn','Clear-ProcessCheckCache','Close-AppsBeforeManualShutdown','Confirm-AdbTransportFailure','ConvertTo-NativeArgument','Enter-EmulatorLoadingSlot','Enter-LauncherAdbInterval','Format-LauncherLogReason','Get-AdbTransportFailure','Get-AppAttemptFailureKey','Get-InstanceInfo','Get-LoadingLimitPolicy','Get-NoRootConfigPath','Get-NoRootRootMode','Get-UniversalAdbInterval','Initialize-LauncherAdbInterval','Invoke-Android','Invoke-LauncherCloseInstance','Invoke-Ld','Invoke-NoRootNative','New-LdCommandTimeoutError','Prepare-GameAppDataForOpening','Register-AppAttemptFailure','Register-FlowStageTimeout','Register-GameAttemptFailure','Request-EmulatorLoadingSlot','Request-InstanceRestoration','Reset-AppCrashTracking','Set-BootRequestPhase','Set-EmulatorLiveObservation','Set-EmulatorRestoreRequired','Start-LauncherProcess','Sync-AppCrashBoot','Test-EmulatorResponsive','Test-FlowStopRequested','Test-LoadingActionPermission','Test-StatusCheckCommand','Wait-FlowPause','Wait-LoadingActionPermission','Wait-StatusCheckSlot','Write-FlowStatus')}

function Invoke-LauncherCloseInstance {
    param($Settings,[int]$Id,$InstanceInfo)
    $Config=$Settings.Clone();$InstanceIndex=$Id;$script:PoolRole=$null;$script:AppDataAdbSerial=$null;$script:LastStatusCheckFinishedTicks=0
    $failures=New-Object 'System.Collections.Generic.List[string]';$blocked=$false;$cancelled=$false
    try{
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Instance shutdown cancelled.')}
        $responsive=Test-EmulatorResponsive -InstanceInfo $InstanceInfo
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Instance shutdown cancelled.')}
        if($responsive){
            Write-FlowStatus 'Android is responding. Closing game apps through the regular LDPlayer killapp flow...'
            try{Close-AppsBeforeManualShutdown}
            catch [OperationCanceledException]{throw}
            catch{
                if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Instance shutdown cancelled.')}
                if(-not $_.Exception.Data['ManualShutdownAdbUnavailable'] -and (Test-EmulatorResponsive -InstanceInfo $InstanceInfo)){
                    $failures.Add("LDPlayer $Id apps: "+$_.Exception.Message);$blocked=$true
                    Write-FlowStatus 'App closure was not confirmed and Android is still responding. Skipping built-in quit for this instance; the final force-close phase will handle remaining processes.'
                }else{Write-FlowStatus 'Android or ADB stopped responding during app closure. Closing this instance immediately through LDPlayer.'}
            }
        }else{Write-FlowStatus 'Android is not responding. Closing this instance immediately through LDPlayer.'}
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Instance shutdown cancelled.')}
        if(-not $blocked){
            try{$null=Invoke-Ld -Arguments @('quit','--index',"$Id");Write-FlowStatus 'LDPlayer built-in close command sent.'}
            catch [OperationCanceledException]{throw}
            catch{$failures.Add("LDPlayer $Id close: "+$_.Exception.Message)}
        }
    }catch [OperationCanceledException]{$cancelled=$true}
    return @{Id=$Id;Blocked=$blocked;Cancelled=$cancelled;Errors=$failures.ToArray()}
}

function Invoke-LauncherCloseRunningInstances {
    param([string]$Directory,[string]$StopFile='')
    $paths=Get-LauncherRunPaths $Directory;$mutex=New-Object Threading.Mutex $false,$paths.MutexName;$held=$false
    $pool=$null;$jobs=New-Object 'System.Collections.Generic.List[object]';$ownStopFile=-not [bool]$StopFile
    if($ownStopFile){$StopFile=Join-Path ([IO.Path]::GetTempPath()) ('launcher-close-'+[guid]::NewGuid().ToString('N')+'.stop')}
    try{
        try{$held=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$held=$true}
        if(-not $held){throw 'Automation is still running. Wait for Stop to finish before closing instances.'}
        $configPath=(Get-LauncherConfigPath $Directory);$Config=Get-LauncherRuntimeSettings $configPath
        $values=Read-LauncherUiConfig $configPath
        
        $Config.LauncherRelaunchDelay=0;$Config.CommandTimeout=10;$Config.StopFilePath=$StopFile
        $inventory=Get-BootInventory $Config
        $ids=@($inventory.Values|Where-Object{$_.ProcessId -gt 0}|ForEach-Object{[int]$_.Id}|Sort-Object -Unique)
        $failures=New-Object 'System.Collections.Generic.List[string]';$blocked=New-Object 'System.Collections.Generic.List[int]';$cancelled=$false
        if($ids.Count -and -not (Test-FlowStopRequested)){
            $definitions=foreach($name in @(Get-LauncherShutdownWorkerFunctionNames)){'function '+$name+" {`r`n"+(Get-Command $name -CommandType Function).Definition+"`r`n}"}
            $definitions=$definitions -join "`r`n"
            $pool=[Management.Automation.Runspaces.RunspaceFactory]::CreateRunspacePool($ids.Count,$ids.Count)
            $pool.ApartmentState='STA';$pool.ThreadOptions='ReuseThread';$pool.Open()
            Write-Host "Starting $($ids.Count) temporary shutdown workers for $($ids.Count) running instances."
            foreach($id in $ids){
                if(Test-FlowStopRequested){$cancelled=$true;break}
                $task=[Management.Automation.PowerShell]::Create();$task.RunspacePool=$pool
                try{
                    $null=$task.AddScript('param($Definitions,$Settings,$Id,$Info) $ErrorActionPreference="Stop"; . ([scriptblock]::Create($Definitions)); Invoke-LauncherCloseInstance -Settings $Settings -Id $Id -InstanceInfo $Info').AddArgument($definitions).AddArgument($Config).AddArgument([int]$id).AddArgument($inventory[$id])
                    $handle=$task.BeginInvoke();$jobs.Add(@{Id=[int]$id;Task=$task;Handle=$handle;Done=$false})
                }catch{$task.Dispose();$failures.Add("LDPlayer $id shutdown could not start: "+$_.Exception.Message);$blocked.Add([int]$id)}
            }
            do{
                if(Test-FlowStopRequested){$cancelled=$true}
                foreach($job in $jobs){
                    if($job.Done){continue}
                    foreach($entry in @($job.Task.Streams.Information.ReadAll())){if($entry.MessageData){Write-Host ([string]$entry.MessageData)}}
                    if(-not $job.Handle.IsCompleted){continue}
                    try{
                        $result=@($job.Task.EndInvoke($job.Handle))
                        if($job.Task.Streams.Error.Count){throw $job.Task.Streams.Error[0].Exception}
                        if(-not $result.Count){throw 'Shutdown worker returned no result.'}
                        $summary=$result[-1]
                        if($summary.Cancelled){$cancelled=$true}
                        if($summary.Blocked){$blocked.Add([int]$job.Id)}
                        foreach($message in @($summary.Errors)){if($message){$failures.Add([string]$message)}}
                    }catch{if(-not $cancelled){$failures.Add("LDPlayer $($job.Id) shutdown failed: "+$_.Exception.Message)};$blocked.Add([int]$job.Id)}
                    finally{
                        foreach($entry in @($job.Task.Streams.Information.ReadAll())){if($entry.MessageData){Write-Host ([string]$entry.MessageData)}}
                        $job.Task.Dispose();$job.Task=$null;$job.Done=$true
                    }
                }
                if(@($jobs|Where-Object{-not $_.Done}).Count){Start-Sleep -Milliseconds 50}
            }while(@($jobs|Where-Object{-not $_.Done}).Count)
        }elseif(Test-FlowStopRequested){$cancelled=$true}
        $deadline=[datetime]::UtcNow.AddSeconds(10)
        do{
            $inventory=Get-BootInventory $Config
            $remaining=@($inventory.Values|Where-Object{$_.ProcessId -gt 0}|Sort-Object Id|ForEach-Object{@{Name=('LDPlayer '+$_.Id);Id=[int]$_.Id}})
            if(Test-FlowStopRequested){$cancelled=$true}
            if(-not $remaining.Count -or $cancelled -or @($remaining|Where-Object{$_.Id -notin $blocked}).Count -eq 0){break}
            Start-Sleep -Milliseconds 250
        }while([datetime]::UtcNow -lt $deadline)
        $stoppedCount=@($ids|Where-Object{$_ -notin @($remaining.Id)}).Count
        $forceStoppedCount=0;$forceCloseRan=$false
        if(-not $cancelled -and -not (Test-FlowStopRequested)){
            Write-Host 'Built-in instance close phase finished. Force closing remaining dnplayer.exe, ld9boxheadless.exe, ld9BoxSVC.exe and adb.exe processes...'
            $force=Invoke-LauncherForceCloseProcesses $Directory
            $forceCloseRan=$true;$forceStoppedCount=[int]$force.StoppedCount
            $remaining=@($force.Remaining)
            foreach($message in @($force.Errors)){if($message){$failures.Add([string]$message)}}
            if(-not $remaining.Count){$stoppedCount=$ids.Count}
        }else{$cancelled=$true}
        return @{StoppedCount=$stoppedCount;Remaining=$remaining;Errors=$failures.ToArray();Cancelled=$cancelled;WorkerCount=$jobs.Count;ForceCloseRan=$forceCloseRan;ForceStoppedCount=$forceStoppedCount}
    }finally{
        if(@($jobs|Where-Object{-not $_.Done}).Count){try{[IO.File]::WriteAllText($StopFile,'stop')}catch{}}
        foreach($job in $jobs){if($job.Task){try{if(-not $job.Handle.IsCompleted){$job.Task.Stop()};$null=$job.Task.EndInvoke($job.Handle)}catch{}finally{$job.Task.Dispose()}}}
        if($pool){try{$pool.Close()}catch{};try{$pool.Dispose()}catch{}}
        if($ownStopFile -and [IO.File]::Exists($StopFile)){[IO.File]::Delete($StopFile)}
        if($held){$mutex.ReleaseMutex()};$mutex.Dispose()
    }
}

function Start-LauncherUiStopAndClose {
    param([switch]$WithoutApps)
    if($Ui.RenewTask){throw 'Wait for emulator renewal to finish or cancel it first.'}


    Stop-LauncherUiAccountForm
    if($Ui.ExportTask -or $Ui.ImportTask){throw 'Wait for app-data export/import to finish or cancel it first.'}
    if($Ui.ForceClosePending -or $Ui.ForceCloseTask){return}
    $Ui.CloseWithoutApps=[bool]$WithoutApps
    $Ui.CloseCancelPath=Join-Path ([IO.Path]::GetTempPath()) ('launcher-close-'+[guid]::NewGuid().ToString('N')+'.stop')
    $Ui.CloseCancelRequested=$false;$Ui.CloseInstances=$true;$Ui.ForceClosePending=$true
    try{
        Stop-LauncherUiRun -AutomationOnly
        Add-LauncherUiLog $(if($WithoutApps){"Close emulators requested for all running instances, including excluded IDs. Waiting for automation to stop; app closure will be skipped.`r`n"}else{"Stop and close requested for ALL running LDPlayer instances, including excluded IDs. Waiting for automation and active file operations to finish...`r`n"})
        Update-LauncherUi
    }catch{$Ui.ForceClosePending=$false;$Ui.CloseInstances=$false;throw}
}

function Confirm-LauncherUiForceClose {
    if($Ui.RenewTask){throw 'Wait for emulator renewal to finish or cancel it first.'}

    if($Ui.ExportTask -or $Ui.ImportTask){throw 'Wait for app-data export/import to finish or cancel it first.'}
    if($Ui.ForceClosePending -or $Ui.ForceCloseTask){return}
    $message="Force close ALL running dnplayer.exe, ld9boxheadless.exe, ld9BoxSVC.exe and adb.exe processes?`r`n`r`nThis affects every LDPlayer instance, including excluded instances. Unsaved app progress may be lost.`r`n`r`nThe tool will stop its workers and finish any active disk operation before force closing these processes."
    $answer=[Windows.Forms.MessageBox]::Show($Ui.Form,$message,'Force close LDPlayer',[Windows.Forms.MessageBoxButtons]::YesNo,[Windows.Forms.MessageBoxIcon]::Warning,[Windows.Forms.MessageBoxDefaultButton]::Button2)
    if($answer -ne [Windows.Forms.DialogResult]::Yes){return}

    Stop-LauncherUiAccountForm
    $Ui.CloseInstances=$false;$Ui.CloseWithoutApps=$false;$Ui.ForceClosePending=$true
    try{
        Stop-LauncherUiRun
        Add-LauncherUiLog "Force close confirmed. Waiting for automation and any log/window operations to stop...`r`n"
        Update-LauncherUi
    }catch{$Ui.ForceClosePending=$false;throw}
}

function Complete-LauncherUiForceClose {
    $graceful=[bool]$Ui.CloseInstances
    $withoutApps=$graceful -and [bool]$Ui.CloseWithoutApps
    $button=if($withoutApps){$Ui.CloseEmulators}elseif($graceful){$Ui.StopClose}else{$Ui.ForceClose}
    $label=if($withoutApps){'Close emulators'}elseif($graceful){'Stop and close'}else{'Force close'}
    $idleText=if($withoutApps){'Close emulators'}elseif($graceful){'Stop and close instances'}else{'Force close LDPlayer'}
    if($Ui.ForceClosePending -and -not $Ui.ForceCloseTask){
        if(($Ui.Process -and -not $Ui.Process.HasExited) -or (Test-LauncherRunning $Ui.Directory) -or $Ui.ArrangeTask -or $Ui.AccountFormTask){return}
        $worker=[Management.Automation.PowerShell]::Create()
        try{
            $names=@(Get-LauncherCloseTaskFunctionNames)
            $action='Invoke-LauncherForceCloseProcesses'
            if($graceful){
                $names=@(Get-LauncherCloseTaskFunctionNames -Graceful)
                $action=if($withoutApps){'Invoke-LauncherBatchCloseRunningInstances'}else{'Invoke-LauncherCloseRunningInstances'}
            }
            $definitions=foreach($name in $names){'function '+$name+" {`r`n"+(Get-Command $name -CommandType Function).Definition+"`r`n}"}
            $null=$worker.AddScript('param($Definitions,$Directory,$Action,$StopFile) $ErrorActionPreference="Stop"; . ([scriptblock]::Create($Definitions)); if($Action -in @("Invoke-LauncherCloseRunningInstances","Invoke-LauncherBatchCloseRunningInstances")){ & $Action $Directory -StopFile $StopFile }else{ & $Action $Directory }').AddArgument(($definitions -join "`r`n")).AddArgument($Ui.Directory).AddArgument($action).AddArgument([string]$Ui.CloseCancelPath)
            $handle=$worker.BeginInvoke();$Ui.ForceCloseTask=@{Worker=$worker;Handle=$handle}
            Add-LauncherUiLog $(if($withoutApps){"Closing all emulators through LDPlayer close-all; app closure skipped...`r`n"}elseif($graceful){"Closing apps, then all running instances through LDPlayer...`r`n"}else{"Force closing dnplayer.exe, ld9boxheadless.exe, ld9BoxSVC.exe and adb.exe...`r`n"})
        }catch{$worker.Dispose();$Ui.ForceClosePending=$false;$Ui.CloseInstances=$false;$Ui.CloseWithoutApps=$false;Set-LauncherUiProperty $button Text ($label+': retry');Add-LauncherUiLog ($label+' could not start: '+$_.Exception.Message+"`r`n");return}
    }
    $task=$Ui.ForceCloseTask
    if($task){foreach($entry in @($task.Worker.Streams.Information.ReadAll())){if($entry.MessageData){Add-LauncherUiLog ([string]$entry.MessageData+"`r`n")}}}
    if(-not $task -or -not $task.Handle.IsCompleted){return}
    try{
        $result=@($task.Worker.EndInvoke($task.Handle))
        if($task.Worker.Streams.Error.Count){throw $task.Worker.Streams.Error[0].Exception}
        if(-not $result.Count){throw 'No instance-close result was returned.'}
        $summary=$result[-1]
        if($graceful -and $summary.ForceCloseRan){Add-LauncherUiLog ("Final force close stopped $($summary.ForceStoppedCount) remaining LDPlayer process(es).`r`n")}
        if($graceful -and $summary.Cancelled){
            Add-LauncherUiLog ("$label cancelled. $($summary.StoppedCount) instance(s) already closed; remaining instances were left open.`r`n")
            Set-LauncherUiProperty $button Text $idleText
        }elseif(@($summary.Remaining).Count){
            $details=(@($summary.Remaining|ForEach-Object{if($graceful){$_.Name}else{$_.Name+' (PID '+$_.Id+')'}}) -join ', ')
            Add-LauncherUiLog ($label+' incomplete. Still running: '+$details+'. '+(@($summary.Errors) -join '; ')+"`r`n")
            Set-LauncherUiProperty $button Text ($label+': retry')
        }else{
            Add-LauncherUiLog $(if($graceful){"$label finished. $($summary.StoppedCount) instance(s) closed; no running instances remain.`r`n"}else{"Force close finished. $($summary.StoppedCount) matching process(es) stopped; none remain.`r`n"})
            if($graceful -and @($summary.Errors).Count){Add-LauncherUiLog ('App/close warnings: '+(@($summary.Errors) -join '; ')+"`r`n")}
            Set-LauncherUiProperty $button Text $idleText
        }
    }catch{Add-LauncherUiLog ($label+' failed: '+$_.Exception.GetBaseException().Message+"`r`n");Set-LauncherUiProperty $button Text ($label+': retry')}
    finally{
        $task.Worker.Dispose();$Ui.ForceCloseTask=$null;$Ui.ForceClosePending=$false;$Ui.CloseInstances=$false;$Ui.CloseWithoutApps=$false
        if($graceful){if($Ui.CloseCancelPath -and [IO.File]::Exists($Ui.CloseCancelPath)){[IO.File]::Delete($Ui.CloseCancelPath)};$Ui.CloseCancelPath=$null;$Ui.CloseCancelRequested=$false;if($Ui.Tabs){$Ui.Tabs.SelectedTab=$Ui.SettingsTab}}
    }
}

function Get-LauncherWindowLayoutSettings {
    param([string]$ConfigPath,[hashtable]$Overrides=@{})
    $values=Read-LauncherUiConfig $ConfigPath
    foreach($key in $Overrides.Keys){$values[$key]=$Overrides[$key]}
    $folder=[string]$values.LdPlayerInstallPath
    if(-not $folder -and $values.LdConsolePath){$folder=[IO.Path]::GetDirectoryName([string]$values.LdConsolePath)}
    if(-not $folder){$folder='C:\LDPlayer\LDPlayer9'}
    $folder=[IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($folder.Trim('"')))
    $console='';foreach($name in @('ldconsole.exe','dnconsole.exe')){$candidate=Join-Path $folder $name;if([IO.File]::Exists($candidate)){$console=$candidate;break}}
    if(-not $console){throw 'Check the LDPlayer installation folder in Settings.'}
    $columns=10
    if($values.InstancesPerRow -and (-not [int]::TryParse([string]$values.InstancesPerRow,[ref]$columns) -or $columns -lt 1 -or $columns -gt 50)){throw 'Instances per row must be a whole number from 1 to 50.'}
    $excluded=@(foreach($part in ([string]$values.ExcludedLdPlayerIds -split ',')){
        if(-not $part.Trim()){continue};$id=0
        if(-not [int]::TryParse($part.Trim(),[ref]$id) -or $id -lt 0){throw 'Excluded emulator IDs must be comma-separated nonnegative numbers.'};$id
    })
    return @{ConfigFilePath=$ConfigPath;LdPlayerInstallPath=$folder;LdConsolePath=$console;InstancesPerRow=$columns;ExcludedLdPlayerIds=$excluded;CommandTimeout=10;MinCheckDelay=0;LdPlayerIds=@()}
}

function Start-LauncherUiWindowArrangement {
    if($Ui.RenewTask){throw 'Wait for emulator renewal to finish or cancel it first.'}

    if($Ui.ExportTask -or $Ui.ImportTask){throw 'Wait for app-data export/import to finish or cancel it first.'}
    if($Ui.ForceClosePending -or $Ui.ForceCloseTask){throw 'Wait for force close to finish.'}
    if($Ui.ArrangeTask){return}
    $busy=($Ui.Process -and -not $Ui.Process.HasExited) -or (Test-LauncherRunning $Ui.Directory)
    if($busy -and $Ui.Operation -eq 'Reset'){throw 'Wait for Reset to finish before arranging windows.'}
    $overrides=@{}
    if(-not $busy){
        $null=$Ui.Settings.EndEdit()
        foreach($row in $Ui.Settings.Rows){if($row.Tag -in @('InstancesPerRow','ExcludedLdPlayerIds','LdPlayerInstallPath','LdConsolePath')){$overrides[[string]$row.Tag]=[string]$row.Cells[1].Value}}
    }
    if($Ui.InstancesPerRow){$overrides.InstancesPerRow=[string][int]$Ui.InstancesPerRow.Value}
    $settings=Get-LauncherWindowLayoutSettings $Ui.ConfigPath $overrides
    if($busy -and $Ui.ServerGroup -and $Ui.ServerGroup.SelectedIndex -gt 0){
        $groupPath=Join-Path $Ui.RunDirectory 'server-group.json';if(-not [IO.File]::Exists($groupPath)){throw 'Wait for the selected group to finish initializing before arranging windows.'}
        $group=ConvertFrom-Json ([IO.File]::ReadAllText($groupPath));$settings.LauncherServerGroup=[int]$group.Number;$settings.LauncherGroupIds=@($group.Ids);$settings.LauncherGroupOrigins=@($group.Origins)
    }
    $names=@('Read-LauncherLiveWindowColumns','Get-LauncherBatchNativeListing','Get-LauncherWindowListing','Invoke-LauncherWindowArrangement','Get-LauncherRunPaths','ConvertTo-NativeArgument','Test-StatusCheckCommand','Wait-StatusCheckSlot','Start-LauncherProcess','Invoke-Ld','New-LdCommandTimeoutError','Clear-ProcessCheckCache','Initialize-EmulatorWindowLayoutNative','Get-EmulatorWindowInventory','Get-EmulatorHostWindowGeometry','Get-EmulatorWindowWorkArea','Get-EmulatorWindowLayoutPlan','Get-LauncherGroupWindowLayoutPlan','Test-LauncherServerGroupId','Get-LauncherRecoveryPaths','Get-LauncherConfigRoot','Set-EmulatorHostWindowPlacement','Update-EmulatorWindowLayout')
    $definitions=foreach($name in $names){'function '+$name+" {`r`n"+(Get-Command $name -CommandType Function).Definition+"`r`n}"}
    $worker=[Management.Automation.PowerShell]::Create()
    try{
        $code='param($Definitions,$Settings) $ErrorActionPreference="Stop"; . ([scriptblock]::Create($Definitions)); $Config=$Settings; function Invoke-Ld {param($Arguments,$TimeoutSeconds) if($Arguments[0] -ne "list2"){throw "Window arrangement may only read the emulator list."}; Get-LauncherWindowListing $Config}; Invoke-LauncherWindowArrangement $Settings'
        $null=$worker.AddScript($code).AddArgument(($definitions -join "`r`n")).AddArgument($settings)
        $handle=$worker.BeginInvoke();$Ui.ArrangeTask=@{Worker=$worker;Handle=$handle;Columns=$settings.InstancesPerRow;Group=[bool]$settings.LauncherServerGroup}
        Set-LauncherUiProperty $Ui.Arrange Enabled $false
        Set-LauncherUiProperty $Ui.ArrangeStatus Text 'Arranging windows...'
        Set-LauncherUiProperty $Ui.ArrangeStatus ForeColor ([Drawing.Color]::FromArgb(153,169,190))
    }catch{$worker.Dispose();throw}
}

function Complete-LauncherUiWindowArrangement {
    $task=$Ui.ArrangeTask
    if(-not $task -or -not $task.Handle.IsCompleted){return}
    try{
        $result=@($task.Worker.EndInvoke($task.Handle))
        if($task.Worker.Streams.Error.Count){throw $task.Worker.Streams.Error[0].Exception}
        $count=if($result.Count){[int]$result[-1]}else{0}
        $message=if($count -and $task.Group){"Arranged $count group windows across the screen."}elseif($count){"Arranged $count windows, $($task.Columns) per row."}else{'No included emulator windows are ready. Try again after they open.'}
        Set-LauncherUiProperty $Ui.ArrangeStatus Text $message
        Set-LauncherUiProperty $Ui.ArrangeStatus ForeColor ([Drawing.Color]::FromArgb(135,211,159))
        Add-LauncherUiLog ($message+"`r`n")
    }catch{
        Set-LauncherUiProperty $Ui.ArrangeStatus Text $_.Exception.GetBaseException().Message
        Set-LauncherUiProperty $Ui.ArrangeStatus ForeColor ([Drawing.Color]::FromArgb(255,135,140))
        Add-LauncherUiLog ('Arrange windows: '+$_.Exception.GetBaseException().Message+"`r`n")
    }finally{$task.Worker.Dispose();$Ui.ArrangeTask=$null;Set-LauncherUiProperty $Ui.Arrange Enabled $true}
}



function Initialize-LauncherOutputReader {Initialize-LauncherLogUiNative}

function Clear-LauncherRunState {
    param([string]$Directory)
    if(-not $Directory -or -not [IO.Directory]::Exists($Directory)){return}
    $full=[IO.Path]::GetFullPath($Directory);$tempRoot=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')+'\'
    if(-not $full.StartsWith($tempRoot,[StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetFileName($full) -notmatch '^launcher-[a-f0-9]{32}$'){return}
    foreach($item in @(Get-ChildItem -LiteralPath $full -Force)){
        if($item.Name -match '^boot-.*[.]json$|^(?:loading-policy[.]json|worker-status[.]json|last-launch[.]txt|replacement-handoffs|window-layout)$'){Remove-LauncherQueueItem $item.FullName $full}
    }
}

function Read-LauncherUiSettings {
    $values=Read-LauncherUiConfig $Ui.ConfigPath
    if($Ui.UsePlaceId){$Ui.UsePlaceId.Checked=([string]$values.AllEmulatorsUsePlaceId -eq '1')};if($Ui.PlaceId){$Ui.PlaceId.Text=[string]$values.AllEmulatorsPlaceId}
    if($Ui.InstancesPerRow){$columns=10;if(-not [int]::TryParse([string]$values.InstancesPerRow,[ref]$columns) -or $columns -lt 1 -or $columns -gt 50){throw 'Instances per row must be a whole number from 1 to 50.'};$Ui.LoadingWindowColumns=$true;try{$Ui.InstancesPerRow.Value=$columns}finally{$Ui.LoadingWindowColumns=$false}}
    Update-LauncherPiaGroupChoices -ReloadSelection
    Restore-LauncherLaunchChoices
    if(-not $values.Contains('UniversalAdbInterval')){$values['UniversalAdbInterval']='2'}
    if(-not $values.Contains('RobloxEndpointProxy')){$values['RobloxEndpointProxy']=''}
    if(-not $values.Contains('AppAttemptFailureLimit')){$values['AppAttemptFailureLimit']='3'}
    if(-not $values.Contains('AppStateRecoveryTimeout')){$values['AppStateRecoveryTimeout']='30'}
    if(-not $values.Contains('ResetInstanceCount')){$values['ResetInstanceCount']='15'}
    if(-not $values.Contains('InstancesPerRow')){$values['InstancesPerRow']='10'}
    foreach($key in @('PackageCheckFailuresBeforeRestart','PackageCheckRecoveryCyclesBeforeRestore','AppCrashLimit')){if(-not $values.Contains($key)){$values[$key]='2'}}
    if(-not $values.Contains('MaxRestoringInstances')){$values['MaxRestoringInstances']='1'}
    if(-not $values.Contains('LoadingInstanceThreshold')){$values['LoadingInstanceThreshold']='10'}
    if(-not $values.Contains('MaxLoadingInstancesAboveThreshold')){$values['MaxLoadingInstancesAboveThreshold']='3'}
    if(-not $values.Contains('PackageCheckRetryDelay')){$values['PackageCheckRetryDelay']='10'}

    if(-not $values.Contains('RecoveryMode')){$values['RecoveryMode']='Backup'}
    if(-not $values.Contains('RecoveryTemplateId')){$values['RecoveryTemplateId']='0'}
    $labels=@{PiaProtectedTimeout='Wait for PIA green top bar (seconds)';VpnPollInterval='VPN check interval (seconds)';VpnFailuresBeforeInstanceRestoration='Consecutive VPN failures before instance restoration';UniversalAdbInterval='Universal ADB interval (seconds)';RobloxEndpointInterval='Roblox endpoint interval (seconds)';RobloxEndpointProxy='Roblox endpoint proxy (login:password@host:port)';AppStateRecoveryTimeout='Unknown/hidden/closed app timeout (seconds)';AppAttemptFailureLimit='Failed app/game attempts before instance restoration';GamePackages='Game app packages';MaxLoadingInstances='Emulators loading at once';MaxRestoringInstances='Concurrent instance restorations';InstanceOpenTimeoutLimit='Startup timeouts before instance restoration';GameOpenTimeoutLimit='Game timeouts before instance restoration';RestoreBackupFile='Restore backup (.ldbk)';AutoRestartHours='Restart after (hours)';ExcludedLdPlayerIds='Excluded emulator IDs';LdPlayerInstallPath='LDPlayer installation folder';GameCheckInterval='Game check interval (seconds)';GameHomeTimeout='Home timeout after link (seconds)';GameJoinTimeout='Join timeout (seconds)';LauncherOpenTimeout='Game app opening timeout (seconds)'}
    $Ui.Settings.Rows.Clear()
    $labels['InstancesPerRow']='Instances per row'
    $labels['ResetInstanceCount']='Game emulators after reset (plus template 0)'
    $labels['InstanceOpenTimeoutLimit']='Startup attempts before disk recovery'
    $labels['PackageCheckRetryDelay']='Pause between package checks (seconds)'

    $labels['RestoreBackupFile']='Reset backup (.ldbk)'
    $labels['PackageCheckFailuresBeforeRestart']='Failed package checks before creating a replacement instance'
    $labels['PackageCheckRecoveryCyclesBeforeRestore']='Failed package-check loads before disk recovery'
    $labels['AppCrashLimit']='Crashes of the same app before instance restoration'
    $labels['MaxLoadingInstances']='Loading limit at/below running threshold'
    $labels['LoadingInstanceThreshold']='Running emulator threshold (0 disables)'
    $labels['MaxLoadingInstancesAboveThreshold']='Loading limit above running threshold'
    $simpleLabels = @{
        LdPlayerInstallPath='LDPlayer installation folder'
        LdConsolePath='LDPlayer command file (ldconsole.exe)'
        GamePackages='Game app package names'
        MaxLoadingInstances='Loading limit at/below running threshold'
        LoadingInstanceThreshold='Running emulator threshold (0 disables)'
        MaxLoadingInstancesAboveThreshold='Loading limit above running threshold'
        MaxRestoringInstances='Concurrent instance restorations'
        EmulatorsPerServerLink='Emulators per server link / group'
        InstanceOpenTimeoutLimit='Startup timeouts before instance restoration'
        VpnFailuresBeforeInstanceRestoration='Consecutive VPN failures before instance restoration'
        AppCrashLimit='Crashes of the same app before instance restoration'
        AppAttemptFailureLimit='Failed app opens or joins before instance restoration'
        EarlyDisconnectWindowSeconds='Early-disconnect window after joining (seconds)'
        EarlyDisconnectFailureLimit='Consecutive early disconnects before instance restoration (per app)'
        MaxServerLinkAttempts='Server-link send attempts (0 unlimited)'
        PiaProtectedTimeout='Wait for PIA green top bar (seconds)'
        LdPlayerOpenTimeout='Android startup timeout (seconds)'
        LauncherOpenTimeout='Game app opening timeout (seconds)'
        GameJoinTimeout='Join marker timeout (seconds)'
        GameHomeTimeout='Home timeout after sending link (seconds)'
        AppStateRecoveryTimeout='Unknown/hidden/closed app timeout (seconds)'
        CommandTimeout='LDPlayer command timeout (seconds)'
        UniversalAdbInterval='Universal ADB interval (seconds)'
        VpnPollInterval='PIA status check interval (seconds)'
        GameCheckInterval='Regular game check interval (seconds)'
        RetryDelay='Recovery retry delay (seconds)'
        InstanceLaunchDelay='Delay between emulator launches (seconds)'
        InstanceRelaunchDelay='Delay before emulator restart (seconds)'
        LauncherRelaunchDelay='Delay before reopening a game app (seconds)'
        AutoRestartHours='Scheduled restart interval (hours; 0 disables)'
        MonitorGame='Regular game checks (1 on, 0 off)'
    }
    foreach($key in $simpleLabels.Keys){$labels[$key]=$simpleLabels[$key]}
    $groups=[ordered]@{
        'Instances and workload'=@('LdPlayerInstallPath','LdConsolePath','GamePackages','MaxLoadingInstances','LoadingInstanceThreshold','MaxLoadingInstancesAboveThreshold','MaxRestoringInstances','EmulatorsPerServerLink','InstancesPerRow')
        'Timeout and failure counts'=@('VpnFailuresBeforeInstanceRestoration','InstanceOpenTimeoutLimit','PackageCheckFailuresBeforeRestart','AppCrashLimit','AppAttemptFailureLimit','EarlyDisconnectFailureLimit','MaxServerLinkAttempts')
        'Timeouts (seconds)'=@('PiaProtectedTimeout','LdPlayerOpenTimeout','LauncherOpenTimeout','GameJoinTimeout','GameHomeTimeout','AppStateRecoveryTimeout','EarlyDisconnectWindowSeconds','CommandTimeout')
        'Check intervals and retry delays (seconds)'=@('VpnPollInterval','UniversalAdbInterval','GameCheckInterval','RobloxEndpointInterval','PollInterval','MinCheckDelay','RetryDelay','PackageCheckRetryDelay','InstanceLaunchDelay','InstanceRelaunchDelay','LauncherRelaunchDelay')
        'Scheduled restart and shutdown'=@('AutoRestartHours')
        'Game monitoring'=@('RobloxEndpointProxy','MonitorGame','GameReadyLogMarker','LogSnapshotLdPlayerId')
    }
    $hidden=@('AllEmulatorsUsePlaceId','AllEmulatorsPlaceId','InstancesPerRow','LaunchMode','SelectedEmulatorGroup','PiaServerGroup','EnableVpnCheck','GroupServerLink','PollInterval','MinCheckDelay','RobloxEndpointProxy','LogSnapshotLdPlayerId','GameReadyLogMarker','PackageCheckFailuresBeforeRestart','PackageCheckRetryDelay','ResetInstanceCount','RestoreBackupFile','RecoveryMode','RecoveryTemplateId','SkipRepairNextStart','ServerLink','GameOpenTimeoutLimit','PackageCheckRecoveryCyclesBeforeRestore','MaxInstanceLaunchAttempts')
    $visible=@($values.Keys|Where-Object{$_ -notin $hidden -and $_ -notmatch '^ServerLink\.[1-9][0-9]*$'})
    $settingNames=New-Object 'System.Collections.Generic.List[string]';$assigned=@{}
    if($visible -contains 'ExcludedLdPlayerIds'){$settingNames.Add('ExcludedLdPlayerIds');$assigned['ExcludedLdPlayerIds']=$true}
    foreach($group in $groups.Keys){
        $names=@($groups[$group]|Where-Object{$_ -in $visible})
        if(-not $names.Count){continue}
        $settingNames.Add('__group__'+$group)
        foreach($name in $names){$settingNames.Add($name);$assigned[$name]=$true}
    }
    $other=@($visible|Where-Object{-not $assigned.ContainsKey($_)})
    if($other.Count){$settingNames.Add('__group__Other settings');foreach($name in $other){$settingNames.Add($name)}}
    foreach($name in $settingNames) {
        if($name.StartsWith('__group__')){
            $index=$Ui.Settings.Rows.Add($name.Substring(9),'');$row=$Ui.Settings.Rows[$index];$row.ReadOnly=$true
            $row.DefaultCellStyle.BackColor=[Drawing.Color]::FromArgb(34,43,57)
            $row.DefaultCellStyle.ForeColor=[Drawing.Color]::FromArgb(218,226,238)
            $row.DefaultCellStyle.Font=[Drawing.Font]::new($Ui.Settings.Font,[Drawing.FontStyle]::Bold)
            $row.MinimumHeight=30;continue
        }
        $label=if($labels.ContainsKey($name)){$labels[$name]}else{[regex]::Replace([string]$name,'([a-z])([A-Z])','$1 $2')}
        $index=$Ui.Settings.Rows.Add([string]$label,[string]$values[$name])
        $Ui.Settings.Rows[$index].Tag=[string]$name
        if($name -eq 'RecoveryMode'){
            $cell=New-Object Windows.Forms.DataGridViewComboBoxCell
            $null=$cell.Items.Add('Template');$null=$cell.Items.Add('Backup')
            $cell.Value=[string]$values[$name];$cell.FlatStyle='Flat';$Ui.Settings.Rows[$index].Cells[1]=$cell
        }
        if($name -eq 'RestoreBackupFile'){
            $cell=New-Object Windows.Forms.DataGridViewComboBoxCell
            $null=$cell.Items.Add('')
            foreach($file in @(Get-ChildItem -LiteralPath $Ui.Directory -Filter '*.ldbk' -File|Sort-Object Name)){$null=$cell.Items.Add($file.Name)}
            if($values[$name] -and -not $cell.Items.Contains([string]$values[$name])){$null=$cell.Items.Add([string]$values[$name])}
            $cell.Value=[string]$values[$name];$cell.FlatStyle='Flat';$Ui.Settings.Rows[$index].Cells[1]=$cell
        }
    }
    $linkKeys=@($values.Keys|Where-Object{$_ -match '^ServerLink\.[1-9][0-9]*$'}|Sort-Object{[int]($_.Split('.')[1])})
    $links=if($linkKeys.Count){@($linkKeys|ForEach-Object{[string]$values[$_]})}else{@([string]$values.ServerLink)}
    $Ui.ServerLinks.Text=(@($links|Where-Object{$_ -and $_.Trim()}|ForEach-Object{$_.Trim()}) -join "`r`n")

    if($Ui.GroupServerLink){$Ui.GroupServerLink.Text=[string]$values.GroupServerLink}
    $Ui.NextBatchInventory=[datetime]::MinValue
    if($Ui.EndpointProxy){$Ui.EndpointProxy.Text=[string]$values.RobloxEndpointProxy}
    $Ui.SkipRepair.Checked=($values.SkipRepairNextStart -eq '1')
    $count=20
    if(-not [int]::TryParse([string]$values.ResetInstanceCount,[ref]$count) -or $count -lt 0 -or $count -gt 1000){throw 'The reset count must be a whole number from 0 to 1000, plus template 0.'}
    $Ui.ResetCount.Value=$count
    Update-LauncherUiInputSizes
}

function Get-LauncherUiServerLinks {
    $links=@($Ui.ServerLinks.Text -split '\r?\n'|ForEach-Object{$_.Trim()}|Where-Object{$_})
    foreach($link in $links){
        $uri=$null
        if(-not [Uri]::TryCreate($link,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -ne 'https'){throw 'Enter one complete https server link per line.'}
    }
    return $links
}

function Update-LauncherUiInputSizes {
    param([ValidateSet('All','Links','Setting')][string]$Part='All')
    if($Part -in @('All','Links') -and $Ui.ServerLinks){
        $width=[math]::Max(120,$Ui.ServerLinks.ClientSize.Width-12)
        $text=if($Ui.ServerLinks.Text){$Ui.ServerLinks.Text}else{' '}
        $flags=[Windows.Forms.TextFormatFlags]::WordBreak -bor [Windows.Forms.TextFormatFlags]::TextBoxControl
        $size=[Windows.Forms.TextRenderer]::MeasureText($text,$Ui.ServerLinks.Font,[Drawing.Size]::new($width,100000),$flags)
        $maxHeight=[math]::Max(100,[int]($Ui.Form.ClientSize.Height*0.3))
        $height=[math]::Min($maxHeight,[math]::Max(48,$size.Height+14))
        if($Ui.ServerLinks.Height -ne $height){$Ui.ServerLinks.Height=$height}
        $count=@($Ui.ServerLinks.Text -split '\r?\n'|Where-Object{$_.Trim()}).Count
        Set-LauncherUiProperty $Ui.LinkCount Text "$count server link(s). One link per line; blank lines are ignored."
    }
    
    if($Part -in @('All','Setting') -and $Ui.Settings -and $Ui.Settings.IsCurrentCellInEditMode -and $Ui.Settings.EditingControl){
        $cell=$Ui.Settings.CurrentCell;$editor=$Ui.Settings.EditingControl
        $width=[math]::Max(80,$cell.Size.Width-12)
        $flags=[Windows.Forms.TextFormatFlags]::WordBreak -bor [Windows.Forms.TextFormatFlags]::TextBoxControl
        $size=[Windows.Forms.TextRenderer]::MeasureText(($editor.Text+' '),$editor.Font,[Drawing.Size]::new($width,100000),$flags)
        Set-LauncherUiProperty $Ui.Settings.Rows[$cell.RowIndex] MinimumHeight ([int][math]::Min(240,[math]::Max(28,$size.Height+10)))
    }
}

function Save-LauncherUiSettings {
    if($Ui.RenewTask){throw 'Wait for emulator renewal to finish or cancel it first.'}

    if(Test-LauncherRunning $Ui.Directory){throw 'Stop the tool before changing settings.'}
    $null=$Ui.Settings.EndEdit()
    $values=@{SkipRepairNextStart=$(if($Ui.SkipRepair.Checked){'1'}else{'0'});ResetInstanceCount=[string][int]$Ui.ResetCount.Value}
    foreach($row in $Ui.Settings.Rows) {
        if($row.IsNewRow -or -not $row.Tag){continue}
        $values[[string]$row.Tag]=[string]$row.Cells[1].Value
    }
    if($Ui.EndpointProxy){$values.RobloxEndpointProxy=$Ui.EndpointProxy.Text.Trim()}
    Assert-LauncherEndpointProxy ([string]$values.RobloxEndpointProxy)
    if($Ui.GroupServerLink){$values.GroupServerLink=$Ui.GroupServerLink.Text.Trim();Assert-LauncherGroupServerLink ([string]$values.GroupServerLink)}

    if($Ui.PiaGroup -and -not $Ui.PiaGroupsUnavailable){$values.PiaServerGroup=[string]$Ui.PiaSelectedCountry}
    if($Ui.ServerGroup){$values.SelectedEmulatorGroup=[string][math]::Max(0,$Ui.ServerGroup.SelectedIndex)}
    if($Ui.LaunchMode){$values.LaunchMode=if(Test-LauncherUiVpnOnly){'VpnOnly'}else{'GamesAndVpn'}}
    if($Ui.InstancesPerRow){$values.InstancesPerRow=[string][int]$Ui.InstancesPerRow.Value}
    if($Ui.UsePlaceId){$values.AllEmulatorsUsePlaceId=if($Ui.UsePlaceId.Checked){'1'}else{'0'}};if($Ui.PlaceId){$values.AllEmulatorsPlaceId=$Ui.PlaceId.Text.Trim()}
    $links=@(Get-LauncherUiServerLinks)
    
    for($i=0;$i -lt $links.Count;$i++){$values['ServerLink.'+($i+1)]=$links[$i]}
    $values.UniversalAdbInterval=Get-UniversalAdbInterval $values
    $values.PollInterval=$values.UniversalAdbInterval;$values.MinCheckDelay=$values.UniversalAdbInterval
    Set-LauncherConfigValues -Path $Ui.ConfigPath -Values $values -ReplaceServerLinks
}



function Read-LauncherUiAccounts {
    $map=$null
    try{
        $Config=Get-LauncherUiRuntimeSettings $Ui.Directory
        $root=Get-GameAppDataRoot $Config
        $files=@();if([IO.Directory]::Exists($root)){$files=@(Get-ChildItem -LiteralPath $root -Directory|Where-Object{$_.Name -match '^\d+$'}|ForEach-Object{Get-Item -LiteralPath (Join-Path $_.FullName 'manifest.json') -ErrorAction SilentlyContinue})}
        $fingerprint=$root+'|'+(@($files|ForEach-Object{$_.FullName+':'+$_.Length+':'+$_.LastWriteTimeUtc.Ticks}) -join '|')
        if($Ui.AccountsFingerprint -ceq $fingerprint){return}
        $models=New-Object 'System.Collections.Generic.List[object]'
        foreach($file in $files){
            $id=[int]$file.Directory.Name;$entry=Get-DiskBackupEntry $Config $id
            if(-not $entry){continue}
            $size=Get-LauncherSessionBackupBytes $entry
            $models.Add([pscustomobject]@{Key=[string]$id;Values=[object[]]@($id,($entry.Manifest.Packages -join ', '),([math]::Round($size/1MB,2).ToString()+' MB'),$entry.Manifest.SavedUtc,'Verified backup','Native LDPlayer instance backup')})
        }
        $grid=$Ui.Accounts;$selected='';$topKey='';$oldCell=$grid.CurrentCell;$horizontal=$grid.HorizontalScrollingOffset
        if($grid.SelectedRows.Count){$selected=[string]$grid.SelectedRows[0].Tag}
        if($grid.FirstDisplayedScrollingRowIndex -ge 0){$topKey=[string]$grid.Rows[$grid.FirstDisplayedScrollingRowIndex].Tag}
        $desired=@{};foreach($model in $models){$desired[$model.Key]=$model}
        $Ui.RefreshingAccounts=$true;$grid.SuspendLayout()
        try{
            
            
            for($i=$grid.Rows.Count-1;$i -ge 0;$i--){if(-not $desired.ContainsKey([string]$grid.Rows[$i].Tag)){$grid.Rows.RemoveAt($i)}}
            $rows=@{};foreach($row in $grid.Rows){$rows[[string]$row.Tag]=$row}
            $position=0
            foreach($model in $models){
                if($rows.ContainsKey($model.Key)){$row=$rows[$model.Key]}
                else{
                    $index=[math]::Min($position,$grid.Rows.Count)
                    $grid.Rows.Insert($index,[object[]]$model.Values)
                    $row=$grid.Rows[$index];$row.Tag=$model.Key;$rows[$model.Key]=$row
                }
                for($column=0;$column -lt $model.Values.Count;$column++){
                    if(-not [object]::Equals($row.Cells[$column].Value,$model.Values[$column])){$row.Cells[$column].Value=$model.Values[$column]}
                }
                $color=[Drawing.Color]::Empty
                if(-not $row.DefaultCellStyle.ForeColor.Equals($color)){$row.DefaultCellStyle.ForeColor=$color}
                $position++
            }
            if($selected -and $rows.ContainsKey($selected)){
                $row=$rows[$selected]
                if($oldCell -and $oldCell.OwningRow -eq $row -and $grid.CurrentCell -ne $oldCell){$grid.CurrentCell=$oldCell}
                if(-not $row.Selected){$grid.ClearSelection();$row.Selected=$true}
            }
            try{
                if($topKey -and $rows.ContainsKey($topKey) -and $rows[$topKey].Visible -and $grid.FirstDisplayedScrollingRowIndex -ne $rows[$topKey].Index){$grid.FirstDisplayedScrollingRowIndex=$rows[$topKey].Index}
                if($grid.HorizontalScrollingOffset -ne $horizontal){$grid.HorizontalScrollingOffset=$horizontal}
            }catch{}
        }finally{$grid.ResumeLayout($false);$Ui.RefreshingAccounts=$false}
        Set-LauncherUiProperty $Ui.AppDataHint Text 'Native LDPlayer backups are stored in backup/<ID>.'
        $Ui.AccountsFingerprint=$fingerprint
    }catch{Set-LauncherUiProperty $Ui.AppDataHint Text 'Could not read an emulator backup. Check the live log and backup folder.'}
    finally{$map=$null}
}

function Get-LauncherResetSettings {
    param([string]$ConfigPath)
    $directory=(Get-LauncherConfigRoot $ConfigPath)
    $values=Read-LauncherUiConfig $ConfigPath
    $settings=Get-LauncherUiRuntimeSettings $directory
    $count=20
    if($values.Contains('ResetInstanceCount') -and (-not [int]::TryParse([string]$values.ResetInstanceCount,[ref]$count) -or $count -lt 0 -or $count -gt 1000)){throw 'ResetInstanceCount must be a whole number from 0 to 1000, excluding template 0.'}
    $settings.ResetInstanceCount=$count;$settings.ConfigFilePath=[IO.Path]::GetFullPath($ConfigPath)
    $install=[string]$values.LdPlayerInstallPath
    if(-not $install -and $values.LdConsolePath){$install=[IO.Path]::GetDirectoryName([string]$values.LdConsolePath)}
    if(-not $install){$install='C:\LDPlayer\LDPlayer9'}
    $settings.LdPlayerInstallPath=[IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($install.Trim('"')))
    $settings.LdConsolePath=''
    foreach($name in @('ldconsole.exe','dnconsole.exe')){
        $candidate=Join-Path $settings.LdPlayerInstallPath $name
        if([IO.File]::Exists($candidate)){$settings.LdConsolePath=$candidate;break}
    }
    if(-not $settings.LdConsolePath){throw 'Check the LDPlayer installation folder before resetting.'}
    $settings.RestoreBackupPath=Join-Path $settings.LdPlayerInstallPath 'vms\leidian0'
    $settings.ResetPendingPath=Join-Path $directory 'launcher-reset.pending.json'
    $hash=[Security.Cryptography.SHA256]::Create()
    try{$digest=[BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($settings.LdPlayerInstallPath.ToLowerInvariant()))).Replace('-','').Substring(0,24)}finally{$hash.Dispose()}
    $settings.ResetMutexName='Local\LauncherReset-'+$digest
    $settings.RestoreMutexName='Local\CodexJoinerRestore-'+$digest
    $settings.RestoreStateDirectory=Initialize-LauncherRecoveryStateDirectory $settings
    return $settings
}

function Assert-LauncherResetNotPending {
    param([string]$Directory)
    if([IO.File]::Exists((Join-Path $Directory 'launcher-reset.pending.json'))){throw 'The previous reset did not finish. Use Reset emulators again to finish rebuilding before starting the tool.'}
    if([IO.File]::Exists((Join-Path $Directory 'launcher-import.pending.json'))){throw 'An app-data import is incomplete. Use Import app data with its original export to resume.'}
}

function Invoke-LauncherResetNative {
    param([string[]]$Arguments,[string]$FilePath=$Config.LdConsolePath,[int]$TimeoutSeconds=0)
    $info=New-Object Diagnostics.ProcessStartInfo
    $info.FileName=$FilePath;$info.Arguments=(@($Arguments|ForEach-Object{ConvertTo-NativeArgument $_}) -join ' ')
    $info.WorkingDirectory=$Config.LdPlayerInstallPath;$info.UseShellExecute=$false;$info.CreateNoWindow=$true
    $info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true;$info.RedirectStandardInput=$true
    $process=New-Object Diagnostics.Process;$process.StartInfo=$info
    try{
        if(-not $process.Start()){throw 'The reset command could not start.'}
        $process.StandardInput.Close()
        $stdout=$process.StandardOutput.ReadToEndAsync();$stderr=$process.StandardError.ReadToEndAsync()
        $timer=[Diagnostics.Stopwatch]::StartNew();$reported=0
        
        while(-not $process.WaitForExit(1000)){
            if($TimeoutSeconds -gt 0 -and $timer.Elapsed.TotalSeconds -ge $TimeoutSeconds){try{$process.Kill()}catch{};throw 'LDPlayer reset status command timed out.'}
            if($timer.Elapsed.TotalSeconds -ge $reported+15){Write-Host ('Reset: waiting for '+$Arguments[0]+' to finish...');$reported=[int]$timer.Elapsed.TotalSeconds}
        }
        $out=$stdout.GetAwaiter().GetResult();$err=$stderr.GetAwaiter().GetResult()
        $diagnosticError=[bool]($err.Trim() -or $out -match '(?im)^\s*(?:error\b|failed\b|failure\b|fatal\b|exception\b|invalid\b|cannot\b|(-1|-2)\s*$)')
        if($process.ExitCode -ne 0 -or $diagnosticError){
            $failure=[InvalidOperationException]::new(('Reset command '+$Arguments[0]+' failed (exit '+$process.ExitCode+'). '+($err.Trim()+"`n"+$out.Trim()).Trim()))
            $failure.Data['NativeCommand']=$Arguments[0];$failure.Data['NativeExitCode']=$process.ExitCode;$failure.Data['NativeDiagnosticError']=$diagnosticError
            throw $failure
        }
        return $out.Trim()
    }finally{$process.Dispose()}
}

function Get-LauncherResetInventory {
    if(-not $Config.ImportOfflineActive){return (Get-LauncherImportNativeInventory)}
    $reason=''
    for($attempt=1;$attempt -le 6;$attempt++){
        Assert-LauncherResetContinue
        try{
            $inventory=Get-LauncherImportNativeInventory
            if(-not $inventory -or $inventory.Count -eq 0){throw 'LDPlayer returned an empty instance list.'}
            return $inventory
        }catch [Management.Automation.PipelineStoppedException]{throw}
        catch{
            $reason=$_.Exception.Message
            if($attempt -eq 6){throw ('LDPlayer instance list is still unavailable after 6 checks. Completed imports were kept. Retry the same export to resume. Last response: '+$reason)}
            if($attempt -eq 1){Write-Host 'LDPlayer instance list is temporarily unavailable. Pausing import and retrying; completed copies are kept.'}
            Write-LauncherImportPhase ("Waiting for LDPlayer instance list (retry $attempt/6)")
            for($tick=0;$tick -lt 30;$tick++){Assert-LauncherResetContinue;Start-Sleep -Milliseconds 100}
        }
    }
}

function Assert-LauncherResetContinue {
    if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Reset stopped after the current disk operation finished. Use Reset emulators again before starting the tool.')}
}

function Assert-LauncherResetClosed {
    $inventory=Get-LauncherResetInventory
    if(@($inventory.Values|Where-Object{$_.Running}).Count){throw 'An emulator is still running. No more reset files will be changed.'}
    return $inventory
}





function Test-LauncherResetBackup {
    $template=Get-LauncherResetTemplateFiles $Config
    $configuration=ConvertFrom-Json ([IO.File]::ReadAllText($template.ConfigFile))
    if($configuration.'basicSettings.standaloneSysVmdk'){throw 'LDPlayer 0 must use the shared-system disk layout.'}
    $xml=[xml]::new();$xml.XmlResolver=$null;$xml.Load($template.VmFile)
    $machine=$xml.SelectSingleNode('//*[local-name()="Machine"]');$data=$xml.SelectSingleNode('//*[local-name()="HardDisk" and @location="data.vmdk"]')
    $descriptor=Get-TemplateDiskDescriptor $template.DataFile
    if(-not $machine -or $machine.name -cne 'leidian0' -or -not $data -or ($descriptor.UuidKind -eq 'VirtualBox' -and $data.uuid.Trim('{}') -ine $descriptor.Uuid)){throw 'LDPlayer 0 VM and data disk identifiers do not match.'}
    $null=Get-TemplateDiskDescriptor $template.SdFile
    Write-Host 'Existing LDPlayer 0 validated as the copy source.'
}
function Initialize-LauncherResetInstance {
    param([int]$Id,[string]$StageDirectory='',[switch]$RefreshTemplate)
    $inventory=Get-LauncherResetInventory
    if($inventory.ContainsKey($Id) -and $inventory[$Id].Running){throw 'The reset target is still running.'}
    $template=Get-LauncherResetTemplateFiles $Config
    $vms=Join-Path $Config.LdPlayerInstallPath 'vms';$source=$template.VmDirectory;$target=Join-Path $vms "leidian$Id"
    $sourceConfig=$template.ConfigFile;$targetConfig=Join-Path $vms "config\leidian$Id.config"
    if($StageDirectory){
        Assert-LauncherManagedPath $StageDirectory $vms
        if($Id -lt 0 -or [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($StageDirectory)) -ine [IO.Path]::GetFullPath($vms) -or [IO.Path]::GetFileName($StageDirectory) -notmatch ('^[.]launcher-reset-'+$Id+'-[a-f0-9]{32}$')){throw 'Reset staging directory does not match its target ID.'}
        if(($Id -gt 0 -and $inventory.ContainsKey($Id) -and -not ($script:ResetNativeIds -and $script:ResetNativeIds[$Id])) -or (-not $RefreshTemplate -and ((Test-Path -LiteralPath $target) -or (Test-Path -LiteralPath $targetConfig)))){throw 'The reset target ID already exists. No instance was overwritten.'}
        $target=Join-Path $StageDirectory 'payload';$targetConfig=Join-Path $StageDirectory 'leidian.config'
    }elseif(-not $inventory.ContainsKey($Id)){throw "New emulator $Id was not registered at the expected ID."}
    foreach($path in @($target,$targetConfig)){Assert-LauncherManagedPath $path $vms}
    $locks=New-Object 'System.Collections.Generic.List[object]'
    try{
        foreach($path in @($sourceConfig,$template.VmFile,(Join-Path $source 'data.vmdk'),(Join-Path $source 'sdcard.vmdk'))){
            if($Id -gt 0){$locks.Add([IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read))}
        }
        $configuration=ConvertFrom-Json ([IO.File]::ReadAllText($sourceConfig))
        if($configuration.'basicSettings.standaloneSysVmdk'){throw 'Reset copying requires the shared-system LDPlayer layout.'}
        $xml=[xml]::new();$xml.XmlResolver=$null;$xml.PreserveWhitespace=$true;$xml.Load($template.VmFile)
        $machine=$xml.SelectSingleNode('//*[local-name()="Machine"]');$data=$xml.SelectSingleNode('//*[local-name()="HardDisk" and @location="data.vmdk"]')
        if(-not $machine -or $machine.name -cne 'leidian0' -or -not $data -or $data.type -cne 'Normal'){throw 'Reset template VM registration is unsupported.'}
        $sourceDescriptor=Get-TemplateDiskDescriptor (Join-Path $source 'data.vmdk')
        $sourceData=$sourceDescriptor.Uuid
        if($sourceDescriptor.UuidKind -eq 'VirtualBox' -and $sourceData -ine $data.uuid.Trim('{}')){throw 'The restored template data disk does not match its VM registration.'}
        if($sourceDescriptor.UuidKind -ne 'VirtualBox'){$sourceData=$data.uuid.Trim('{}')}
        $dataUuid=Get-TemplateTargetUuid $sourceData 0 $Id
        $sourceSd=(Get-TemplateDiskDescriptor (Join-Path $source 'sdcard.vmdk')).Uuid
        if(-not $sourceSd -or $sourceSd -ieq $sourceDescriptor.Uuid){
            $digest=[Security.Cryptography.SHA256]::Create()
            try{$seed=$digest.ComputeHash([Text.Encoding]::UTF8.GetBytes($sourceData+'|sdcard.vmdk'));$sourceSd=([guid]::new([byte[]]$seed[0..15])).ToString()}finally{$digest.Dispose()}
        }
        $sdUuid=Get-TemplateTargetUuid $sourceSd 0 $Id
        $machineUuid=Get-TemplateTargetUuid $machine.uuid.Trim('{}') 0 $Id
        foreach($disk in $xml.SelectNodes('//*[local-name()="HardDisk"]')){
            if($disk -eq $data){continue}
            if($disk.type -cne 'Readonly' -or [IO.Path]::GetFullPath($disk.location) -ine (Join-Path $Config.LdPlayerInstallPath 'system.vmdk')){throw 'Reset template references an unsupported system disk.'}
        }
        $machine.SetAttribute('name',"leidian$Id");$machine.SetAttribute('uuid',"{$machineUuid}");$data.SetAttribute('uuid',"{$dataUuid}")
        foreach($image in $xml.SelectNodes('//*[local-name()="Image"]')){if($image.uuid.Trim('{}') -ieq $sourceData){$image.SetAttribute('uuid',"{$dataUuid}")}}
        foreach($name in @('data.vmdk','sdcard.vmdk')){
            $path=Join-Path $target $name;Assert-LauncherManagedPath $path $vms
            if((Get-Item -LiteralPath $path).Length -ne (Get-Item -LiteralPath (Join-Path $source $name)).Length){throw "The copied disk for emulator $Id has an unexpected length."}
            if($Id -gt 0){$uuid=if($name -eq 'data.vmdk'){$dataUuid}else{$sdUuid};Set-TemplateDiskHostUuid $path $uuid}
        }
        $configuration|Add-Member NoteProperty 'basicSettings.rootMode' $false -Force
    $configuration|Add-Member NoteProperty 'basicSettings.autoRun' $false -Force
        $configuration|Add-Member NoteProperty 'statusSettings.playerName' "LDPlayer-$Id" -Force
        [IO.File]::WriteAllText((Join-Path $target 'leidian.vbox'),$xml.OuterXml,[Text.UTF8Encoding]::new($false))
        [IO.File]::WriteAllText($targetConfig,($configuration|ConvertTo-Json -Depth 30),[Text.UTF8Encoding]::new($false))
    }finally{foreach($lock in $locks){$lock.Dispose()}}
}

function Copy-LauncherResetInstanceFiles {
    param([int]$Id)
    if($Id -lt 0){throw 'The target ID must be nonnegative.'}
    $inventory=Get-LauncherResetInventory
    if($inventory.ContainsKey($Id) -and $inventory[$Id].Running){throw 'The template copy target is running.'}
    $template=Get-LauncherResetTemplateFiles $Config
    $vms=Join-Path $Config.LdPlayerInstallPath 'vms';$source=$template.VmDirectory
    $target=Join-Path $vms "leidian$Id";$targetConfig=Join-Path $vms "config\leidian$Id.config"
    $stage=Join-Path $vms ('.launcher-reset-'+$Id+'-'+[guid]::NewGuid().ToString('N'));$payload=Join-Path $stage 'payload'
    foreach($path in @($target,$targetConfig,$stage)){Assert-LauncherManagedPath $path $vms}
    if($Id -gt 0 -and -not ($script:ResetNativeIds -and $script:ResetNativeIds[$Id]) -and ((Test-Path -LiteralPath $target) -or (Test-Path -LiteralPath $targetConfig))){throw 'The reset copy target already exists.'}
    $locks=New-Object 'System.Collections.Generic.List[object]'
    try{
        foreach($path in $template.Files){
            $locks.Add([IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read))
        }
        $null=[IO.Directory]::CreateDirectory($payload)
        foreach($name in @('data.vmdk','sdcard.vmdk')){[IO.File]::Copy((Join-Path $source $name),(Join-Path $payload $name),$false)}
        Initialize-LauncherResetInstance -Id $Id -StageDirectory $stage -RefreshTemplate
        $inventory=Get-LauncherResetInventory
        if(($Id -gt 0 -and -not ($script:ResetNativeIds -and $script:ResetNativeIds[$Id]) -and ($inventory.ContainsKey($Id) -or (Test-Path -LiteralPath $target) -or (Test-Path -LiteralPath $targetConfig))) -or ($inventory.ContainsKey($Id) -and $inventory[$Id].Running)){throw 'The reset target appeared during copying. Registration was postponed.'}
        Publish-LauncherResetFiles -Id $Id -StageDirectory $stage
    }finally{
        foreach($lock in $locks){$lock.Dispose()}
        if([IO.Directory]::Exists($stage)){
            Assert-LauncherManagedPath $stage $vms
            foreach($child in @(Get-ChildItem -LiteralPath $stage -Force -Recurse)){if($child.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Reset staging cleanup does not follow redirected files.'}}
            [IO.Directory]::Delete($stage,$true)
        }
    }
}

function Publish-LauncherResetFiles {
    param([int]$Id,[string]$StageDirectory)
    $vms=Join-Path $Config.LdPlayerInstallPath 'vms';$target=Join-Path $vms "leidian$Id"
    $payload=Join-Path $StageDirectory 'payload';$targetConfig=Join-Path $vms "config\leidian$Id.config"
    foreach($path in @($target,$payload,$targetConfig,$StageDirectory)){Assert-LauncherManagedPath $path $vms}
    if([IO.Path]::GetFileName($StageDirectory) -notmatch ('^[.]launcher-reset-'+$Id+'-[a-f0-9]{32}$')){throw 'Reset publication stage does not match its target ID.'}
    $inventory=Get-LauncherResetInventory
    if($Id -lt 0 -or ($inventory.ContainsKey($Id) -and $inventory[$Id].Running)){throw 'The target must remain closed during reset publication.'}
    if($Id -gt 0 -and -not ($script:ResetNativeIds -and $script:ResetNativeIds[$Id])){
        if($inventory.ContainsKey($Id) -or [IO.Directory]::Exists($target) -or [IO.File]::Exists($targetConfig)){throw 'The new reset target is already occupied. It was not overwritten.'}
        [IO.Directory]::Move($payload,$target)
        [IO.File]::Move((Join-Path $StageDirectory 'leidian.config'),$targetConfig)
        return
    }
    
    
    $null=[IO.Directory]::CreateDirectory($target)
    foreach($name in @('data.vmdk','sdcard.vmdk','leidian.vbox')){
        $from=Join-Path $payload $name;$to=Join-Path $target $name
        Assert-LauncherManagedPath $from $vms
        Assert-LauncherManagedPath $to $vms
        if([IO.File]::Exists($to)){[IO.File]::Replace($from,$to,[NullString]::Value)}else{[IO.File]::Move($from,$to)}
    }
    $from=Join-Path $StageDirectory 'leidian.config'
    if([IO.File]::Exists($targetConfig)){[IO.File]::Replace($from,$targetConfig,[NullString]::Value)}else{[IO.File]::Move($from,$targetConfig)}
}

function Clear-LauncherResetState {
    Clear-LauncherRenewalState $Config
    $piaClaims=Get-LauncherPiaLocationClaimPath $Config;if([IO.File]::Exists($piaClaims)){[IO.File]::Delete($piaClaims)}
    $piaCache=Get-LauncherPiaCachePath $Config;if([IO.File]::Exists($piaCache)){[IO.File]::Delete($piaCache)}
    Clear-LegacyDiskBackupState
    $directory=(Get-LauncherConfigRoot $Config.ConfigFilePath)
    $appData=[IO.Path]::GetFullPath((Get-GameAppDataRoot $Config))
    if($appData -ine (Join-Path $directory 'backup')){throw 'Reset app-data cleanup target is outside the tool folder.'}
    Assert-LauncherManagedPath $appData $directory
    if([IO.Directory]::Exists($appData)){
        $pendingDirectories=New-Object 'System.Collections.Generic.Stack[string]';$pendingDirectories.Push($appData)
        while($pendingDirectories.Count){
            $next=$pendingDirectories.Pop()
            foreach($child in @(Get-ChildItem -LiteralPath $next -Force)){
                Assert-LauncherManagedPath $child.FullName $appData
                if($child.PSIsContainer){$pendingDirectories.Push($child.FullName)}
            }
        }
        [IO.Directory]::Delete($appData,$true)
    }
    
    $run=Read-LauncherRunRecord $directory
    if($run){Clear-LauncherRunState $run.RunDirectory}
    $warning=Join-Path $directory 'backup-warning.json';if([IO.File]::Exists($warning)){[IO.File]::Delete($warning)}
    Write-Host 'Deleted emulator backups and account metadata. Clearing recovery queues...'
    $vms=Join-Path $Config.LdPlayerInstallPath 'vms'
    foreach($item in @(Get-ChildItem -LiteralPath $vms -Force -Directory)){
        if($item.Name -notmatch '^[.](?:launcher-template|launcher-replacement|launcher-reset)-\d+-[a-f0-9]{32}$'){continue}
        Assert-LauncherManagedPath $item.FullName $vms
        foreach($child in @(Get-ChildItem -LiteralPath $item.FullName -Force -Recurse)){if($child.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Reset staging cleanup does not follow redirected files.'}}
        [IO.Directory]::Delete($item.FullName,$true)
    }
    $history=Get-LauncherRecoveryPaths $Config
    if([IO.File]::Exists($history.History)){[IO.File]::Delete($history.History)}
    if([IO.Directory]::Exists($history.State)){
        foreach($file in @(Get-ChildItem -LiteralPath $history.State -File -Filter 'instance-restoration-*.json')){if($file.Name -match '^instance-restoration-\d+[.]json$'){[IO.File]::Delete($file.FullName)}}
        foreach($file in @(Get-ChildItem -LiteralPath $history.State -File -Filter 'replacement-*.json')){if($file.Name -match '^replacement-\d+[.]json$'){[IO.File]::Delete($file.FullName)}}
    }
    if([IO.Directory]::Exists($Config.RestoreStateDirectory)){
        foreach($file in @(Get-ChildItem -LiteralPath $Config.RestoreStateDirectory -File -Filter 'template-accounts-*.json')){if($file.Name -match '^template-accounts-\d+[.]json$'){[IO.File]::Delete($file.FullName)}}
        foreach($file in @(Get-ChildItem -LiteralPath $Config.RestoreStateDirectory -File -Filter 'restore-*.json')){
            if($file.Name -match '^restore-\d+-[a-f0-9]{32}[.]json$'){
                Assert-LauncherManagedPath $file.FullName $Config.RestoreStateDirectory
                [IO.File]::Delete($file.FullName)
            }
        }
    }
    Clear-LauncherRecoveryQueues
}





function Get-LauncherResetTemplateFiles {
    param($Settings=$Config)
    return (Get-LauncherTemplateFiles $Settings)
}

function Assert-LauncherResetOnlyTemplate {
    param($Settings=$Config)
    $Config=$Settings;$inventory=Get-LauncherResetInventory
    if($inventory.Count -ne 1 -or -not $inventory.ContainsKey(0)){throw 'Reset requires only LDPlayer 0 to exist. Remove other instances manually first; this reset does not delete emulators.'}
    $vms=Join-Path $Settings.LdPlayerInstallPath 'vms'
    foreach($item in @(Get-ChildItem -LiteralPath $vms -Directory)){
        if($item.Name -match '^leidian\d+$' -and $item.Name -cne 'leidian0'){throw ('An old instance folder still exists: '+$item.Name+'. It was not deleted. Only LDPlayer 0 may exist before creating copies.')}
    }
    foreach($item in @(Get-ChildItem -LiteralPath (Join-Path $vms 'config') -Filter 'leidian*.config' -File)){
        if($item.Name -match '^leidian\d+[.]config$' -and $item.Name -cne 'leidian0.config'){throw ('An old instance config still exists: '+$item.Name+'. It was not deleted. Only LDPlayer 0 may exist before creating copies.')}
    }
    return $inventory
}

function Invoke-LauncherGeneralReset {
    $mutex=New-Object Threading.Mutex $false,$Config.ResetMutexName;$held=$false
    $replacementMutex=New-Object Threading.Mutex $false,($Config.RestoreMutexName+'-NewInstance');$replacementHeld=$false;$sourceLocks=$null
    try{
        try{$held=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$held=$true}
        try{$replacementHeld=$replacementMutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$replacementHeld=$true}
        if(-not $held -or -not $replacementHeld -or @(Get-ActiveRestoreInstanceIds).Count){throw 'Another reset/replacement is active. No emulator was deleted or copied.'}
        $inventory=Assert-LauncherResetOnlyTemplate
        if($inventory[0].Running){
            Write-Host 'Closing only template LDPlayer 0 before copying its disks...'
            $null=Invoke-LauncherResetNative @('quit','--index','0')
            $deadline=[datetime]::UtcNow.AddSeconds(60)
            do{
                Assert-LauncherResetContinue;$inventory=Assert-LauncherResetOnlyTemplate
                if(-not $inventory[0].Running){break}
                if([datetime]::UtcNow -ge $deadline){throw 'LDPlayer 0 did not finish closing. No copies were created.'}
                Start-Sleep -Milliseconds 500
            }while($true)
        }
        $template=Get-LauncherResetTemplateFiles
        $sourceLocks=New-Object 'System.Collections.Generic.List[object]'
        foreach($path in $template.Files){$sourceLocks.Add([IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read))}
        Test-LauncherResetBackup
        Assert-LauncherResetContinue
        Write-TemplateStageManifest $Config.ResetPendingPath @{Version=2;Mode='CopiesFromExisting0';Count=$Config.ResetInstanceCount;StartedUtc=[datetime]::UtcNow.ToString('o')}
        $script:ResetNativeIds=@{}
        Clear-LauncherResetState
        $range=if($Config.ResetInstanceCount -gt 0){'1-'+$Config.ResetInstanceCount}else{'none'}
        Write-Host "Keeping LDPlayer 0. Creating exactly $($Config.ResetInstanceCount) new copies (IDs: $range) from its files; no emulator will be deleted."
        for($id=1;$id -le $Config.ResetInstanceCount;$id++){
            Assert-LauncherResetContinue;$null=Assert-LauncherResetClosed
            New-LauncherNativeResetInstance $id
            Write-Host "Copying template 0 files to LDPlayer $id/$($Config.ResetInstanceCount) and assigning its instance/disk registration IDs..."
            Copy-LauncherResetInstanceFiles $id
            $inventory=Assert-LauncherResetClosed
            if($inventory.Count -ne $id+1 -or -not $inventory.ContainsKey($id)){throw 'The created IDs differ from the requested copies. Creation stopped; no instances were deleted.'}
        }
        Assert-LauncherResetContinue;$inventory=Assert-LauncherResetClosed
        if((($inventory.Keys|Sort-Object) -join ',') -cne ((0..$Config.ResetInstanceCount) -join ',')){throw 'The final instance IDs do not match the requested copies.'}
        Set-LauncherConfigValues $Config.ConfigFilePath @{ExcludedLdPlayerIds='0';RecoveryTemplateId='0';ResetInstanceCount=[string]$Config.ResetInstanceCount} -Automatic
        [IO.File]::Delete($Config.ResetPendingPath)
        Write-Host "RESET COMPLETE: created $($Config.ResetInstanceCount) new copies, IDs: $range. Template 0 was kept; saved app data and queues were cleared. All instances are closed."
    }finally{
        if($sourceLocks){foreach($lock in $sourceLocks){$lock.Dispose()}}
        if($replacementHeld){$replacementMutex.ReleaseMutex()};$replacementMutex.Dispose()
        if($held){$mutex.ReleaseMutex()};$mutex.Dispose()
    }
}

function Confirm-LauncherUiReset {
    if($Ui.RenewTask){throw 'Wait for emulator renewal to finish or cancel it first.'}

    if($Ui.AccountFormTask){throw 'Wait for account form filling to finish or cancel it first.'}

    if($Ui.ExportTask -or $Ui.ImportTask){throw 'Wait for app-data export/import to finish or cancel it first.'}
    if($Ui.ForceClosePending -or $Ui.ForceCloseTask){throw 'Wait for force close to finish.'}
    if(($Ui.Process -and -not $Ui.Process.HasExited) -or (Test-LauncherRunning $Ui.Directory)){throw 'Stop the tool before creating emulator copies.'}
    if($Ui.ArrangeTask){throw 'Wait for window arrangement to finish.'}
    $null=$Ui.Settings.EndEdit()
    Save-LauncherUiSettings
    $settings=Get-LauncherResetSettings $Ui.ConfigPath
    try{$null=Get-LauncherResetTemplateFiles $settings}
    catch{
        $message=$_.Exception.Message;Set-LauncherUiProperty $Ui.Backup Text $message;Set-LauncherUiProperty $Ui.Backup ForeColor ([Drawing.Color]::FromArgb(255,185,95))
        Add-LauncherUiLog ($message+"`r`n");Show-LauncherResetTemplateWarning $message;return
    }
    $null=Assert-LauncherResetOnlyTemplate $settings
    $initial=15;if($null -ne $settings.ResetInstanceCount){$initial=[int]$settings.ResetInstanceCount}
    $count=Show-LauncherResetDialog $initial
    if($null -eq $count){return}
    $Ui.ResetCount.Value=[int]$count
    Set-LauncherConfigValues $Ui.ConfigPath @{ResetInstanceCount=[string][int]$count}
    Start-LauncherUiRun -Operation Reset
}

function New-LauncherNativeResetInstance {
    param([int]$Id)
    $inventory=Assert-LauncherResetClosed
    if($inventory.ContainsKey($Id)){
        if($Id -ne 0 -or $inventory.Count -ne 1){throw 'The requested reset ID is already occupied.'}
        Write-Host 'Using the default instance 0 initialized by LDPlayer before applying template files.'
    }else{
        Write-Host "Creating LDPlayer $Id using LDPlayer's built-in new-instance command..."
        $addResultError=$null
        try{$null=Invoke-LauncherResetNative @('add','--name',"LDPlayer-$Id")}
        catch{
            
            
            if($_.Exception.Data['NativeCommand'] -cne 'add' -or [int]$_.Exception.Data['NativeExitCode'] -le 0 -or $_.Exception.Data['NativeDiagnosticError']){throw}
            $addResultError=$_.Exception
        }
        $inventory=Assert-LauncherResetClosed
        if(-not $inventory.ContainsKey($Id) -or $inventory.Count -ne $Id+1){throw "LDPlayer did not create the expected new instance $Id. Reset was stopped before applying template files."}
        $vms=Join-Path $Config.LdPlayerInstallPath 'vms'
        $configFile=Join-Path $vms "config\leidian$Id.config";Assert-LauncherManagedPath $configFile $vms
        $configuration=ConvertFrom-Json ([IO.File]::ReadAllText($configFile))
        if(-not $configuration){throw "Native instance $Id has an incomplete configuration. Reset stopped before applying template files."}
        foreach($name in @('data.vmdk','sdcard.vmdk')){
            $disk=Join-Path $vms "leidian$Id\$name";Assert-LauncherManagedPath $disk $vms
            $stream=[IO.File]::Open($disk,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
            try{
                $magic=New-Object byte[] 4
                if($stream.Length -lt 1024 -or $stream.Read($magic,0,4) -ne 4 -or [Text.Encoding]::ASCII.GetString($magic) -cne 'KDMV'){throw "Native instance $Id has an incomplete $name. Reset stopped before applying template files."}
            }finally{$stream.Dispose()}
        }
        if($addResultError){Write-Host "LDPlayer add returned exit $($addResultError.Data['NativeExitCode']), but instance $Id is registered with valid generated disks and config. Continuing with the template files."}
    }
    if($null -eq $script:ResetNativeIds){$script:ResetNativeIds=@{}}
    $script:ResetNativeIds[$Id]=$true
}







function New-LauncherWorkerStartInfo {
    param([string]$LauncherPath,[string]$Directory,[string]$RunDirectory,[ValidateSet('worker','reset')][string]$Mode)
    $code='$ProgressPreference=''SilentlyContinue''; $ErrorActionPreference=''Stop''; $content=[IO.File]::ReadAllText($env:LAUNCHER_FLOW_FILE); $marker='':LAUNCHER_''+''POWERSHELL''; $offset=$content.LastIndexOf($marker,[StringComparison]::Ordinal); if($offset -lt 0){throw ''The launcher CMD is incomplete: its embedded PowerShell payload is missing.''}; & ([scriptblock]::Create($content.Substring($offset+$marker.Length)))'
    $info=New-Object Diagnostics.ProcessStartInfo
    $info.FileName=Get-LauncherPowerShellPath
    $info.Arguments='-NoProfile -STA -NonInteractive -InputFormat Text -OutputFormat Text -EncodedCommand '+[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))
    $info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.WorkingDirectory=$Directory
    $info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
    $info.StandardOutputEncoding=[Text.UTF8Encoding]::new($false);$info.StandardErrorEncoding=[Text.UTF8Encoding]::new($false)
    $info.EnvironmentVariables['LAUNCHER_FLOW_FILE']=$LauncherPath
    $info.EnvironmentVariables['LAUNCHER_FLOW_MODE']=$Mode
    $info.EnvironmentVariables['LAUNCHER_FLOW_RUN_DIRECTORY']=$RunDirectory
    $info.EnvironmentVariables['LAUNCHER_FLOW_STOP_FILE']=Join-Path $RunDirectory 'stop.request'
    return $info
}

function Start-LauncherUiRun {
    param([ValidateSet('Run','Reset')][string]$Operation='Run')
    if($Ui.RenewTask){throw 'Wait for emulator renewal to finish or cancel it first.'}

    if($Ui.AccountFormTask){throw 'Wait for account form filling to finish or cancel it first.'}

    if($Ui.ExportTask -or $Ui.ImportTask){throw 'Wait for app-data export/import to finish or cancel it first.'}
    if($Ui.ForceClosePending -or $Ui.ForceCloseTask){throw 'Wait for force close to finish.'}
    if($Ui.Process -and -not $Ui.Process.HasExited){throw 'The previous run is still stopping. Wait until the status says Stopped.'}
    if(Test-LauncherRunning $Ui.Directory){throw 'The tool is already running from this folder.'}
    if($Ui.ArrangeTask){throw 'Wait for window arrangement to finish.'}
    if($Operation -ceq 'Run'){Clear-LauncherUiLiveLog}
    if($Operation -eq 'Reset'){$settings=Get-LauncherResetSettings $Ui.ConfigPath}
    else{
        Assert-LauncherResetNotPending $Ui.Directory
        Save-LauncherUiSettings
        $settings=Read-FlowConfig -Path $Ui.ConfigPath
    Assert-LauncherRenewalFinished $settings
        $settings.LauncherVpnOnly=[bool](Test-LauncherUiVpnOnly)
        $group=if($Ui.ServerGroup){[math]::Max(0,$Ui.ServerGroup.SelectedIndex)}else{0}
        Assert-LauncherStartupConnections $settings $group
        if($Ui.PiaGroup -and -not $Ui.PiaGroupsUnavailable){$settings.PiaServerGroup=[string]$Ui.PiaSelectedCountry}
        $null=Initialize-LauncherPiaGroups $settings -RequireSelection -CachedOnly
        if(-not $settings.LauncherVpnOnly){$null=Resolve-LauncherRecoverySource -Settings $settings -Directory $Ui.Directory -CheckClosed}
    }
    $directory=Join-Path ([IO.Path]::GetTempPath()) ('launcher-'+[guid]::NewGuid().ToString('N'))
    $null=New-Item -ItemType Directory -Path $directory
    $mode=if($Operation -eq 'Reset'){'reset'}else{'worker'}
    $info=New-LauncherWorkerStartInfo -LauncherPath $Ui.LauncherPath -Directory $Ui.Directory -RunDirectory $directory -Mode $mode
    if($Operation -eq 'Run' -and -not (Test-LauncherUiVpnOnly) -and $Ui.ServerGroup -and $Ui.ServerGroup.SelectedIndex -gt 0){Assert-LauncherGroupServerLink ([string]$settings.GroupServerLink) -Required}
    $info.EnvironmentVariables['LAUNCHER_SERVER_LINK_GROUP']=if($Operation -eq 'Run' -and -not (Test-LauncherUiVpnOnly) -and $Ui.ServerGroup){[string][math]::Max(0,$Ui.ServerGroup.SelectedIndex)}else{'0'}
    $info.EnvironmentVariables['LAUNCHER_VPN_ONLY']=if($Operation -eq 'Run' -and (Test-LauncherUiVpnOnly)){'1'}else{'0'}
    $Ui.VpnOnlyRun=($Operation -eq 'Run' -and (Test-LauncherUiVpnOnly))
    if($Operation -eq 'Run'){Set-LauncherWorkerLaunchChoices $info $settings}
    $process=New-Object Diagnostics.Process;$process.StartInfo=$info
    Initialize-LauncherOutputReader
    $sink=[LauncherOutputReader]::new($process,(Join-Path $directory 'worker.log'))
    try{if(-not (Start-LauncherProcess $process 'PowerShell worker')){throw 'The tool could not start.'};$sink.Start()}catch{$sink.Dispose();$process.Dispose();throw}
    if($Ui.OutputSink){$Ui.OutputSink.Dispose()}
    if($Ui.Process){$Ui.Process.Dispose()}
    $Ui.OutputSink=$sink
    $Ui.Operation=$Operation;$Ui.Process=$process;$Ui.RunDirectory=$directory;$Ui.StopPending=$false;$Ui.LastWasBusy=$true
    if($Operation -eq 'Run' -and $Ui.Tabs){$Ui.Tabs.SelectedTab=$Ui.LogTab}
    Add-LauncherUiLog $(if($Operation -eq 'Reset'){"Starting confirmed emulator reset...`r`n"}else{"Starting tool...`r`n"})
    Update-LauncherUi
}

function Stop-LauncherUiRun {
    param([switch]$AutomationOnly)
    if(-not $AutomationOnly -and $Ui.CloseInstances -and ($Ui.ForceClosePending -or $Ui.ForceCloseTask)){
        if($Ui.ForceCloseTask){
            if(-not $Ui.CloseCancelRequested){[IO.File]::WriteAllText($Ui.CloseCancelPath,'stop');$Ui.CloseCancelRequested=$true;Add-LauncherUiLog "Cancelling Stop and close. Waiting for the current safe step; remaining instances will stay open...`r`n"}
        }else{
            $Ui.ForceClosePending=$false;$Ui.CloseInstances=$false;$Ui.CloseCancelPath=$null;$Ui.CloseCancelRequested=$false
            Set-LauncherUiProperty $Ui.StopClose Text 'Stop and close instances'
            Add-LauncherUiLog "Stop and close cancelled before instance shutdown began. The automation stop request remains active.`r`n"
        }
        return
    }
    $record=Read-LauncherRunRecord $Ui.Directory
    $path=$null
    if($Ui.Process -and -not $Ui.Process.HasExited -and $Ui.RunDirectory){$path=Join-Path $Ui.RunDirectory 'stop.request'}
    elseif($record -and (Test-LauncherRunning $Ui.Directory)){$path=$record.StopFile}
    if($path){[IO.File]::WriteAllText($path,'stop');$Ui.StopPending=$true;Add-LauncherUiLog "Stop requested. Waiting for workers and any active instance restoration to finish...`r`n"}
}

function Update-LauncherUiWorkerStatus {
    param([bool]$Running,$Record)
    if(-not $Ui.Workers){return}
    if(-not $Running){Update-LauncherEndpointUi -Running:$false;Set-LauncherUiProperty $Ui.Workers Text 'Workers: stopped';if($Ui.EmulatorStatuses){Set-LauncherUiProperty $Ui.EmulatorStatuses Text 'Monitoring stopped'};return}
    if($Ui.Operation -eq 'Reset'){Update-LauncherEndpointUi -Running:$true -Resetting;Set-LauncherUiProperty $Ui.Workers Text 'Workers: waiting for Reset to finish';if($Ui.EmulatorStatuses){Set-LauncherUiProperty $Ui.EmulatorStatuses Text 'Resetting emulators...'};return}
    if(-not $Record){Update-LauncherEndpointUi -Running:$true;Set-LauncherUiProperty $Ui.Workers Text 'Workers: starting...';if($Ui.EmulatorStatuses){Set-LauncherUiProperty $Ui.EmulatorStatuses Text 'Waiting for the first checks...'};return}
    $path=Join-Path $Record.RunDirectory 'worker-status.json'
    try{
        $status=ConvertFrom-Json ([IO.File]::ReadAllText($path))
        Update-LauncherEndpointUi -Endpoint $status.Endpoint -Running:$true
        if($Ui.EmulatorStatuses){
            $entries=@($status.Emulators|Sort-Object {[int]$_.Id}|ForEach-Object{"$($_.Id): $($_.Status)"})
            $statusText=if($entries.Count){$entries -join '  |  '}else{'Waiting for the first checks...'}
            Set-LauncherUiProperty $Ui.EmulatorStatuses Text $statusText
        }
        $items=@(foreach($worker in $status.Workers){
            $name=if($worker.Role -eq 'Monitor'){'Monitor'}elseif($worker.Role -ceq 'Cleanup'){'Cleanup'}else{'Setup '+[int]$worker.Number}
            $value=if($null -eq $worker.InstanceId){'idle'}else{'LDPlayer '+[int]$worker.InstanceId}
            if($worker.Retiring){$value+=' (stopping)'}
            $name+': '+$value
        })
        $text='Workers: '+($items -join '  |  ')
        $restoring=@($status.Workers|Where-Object{$_.Restoring -and $null -ne $_.InstanceId}|ForEach-Object{[int]$_.InstanceId}|Sort-Object -Unique)
        if($restoring.Count){$text+="`r`nInstance restoration: "+(@($restoring|ForEach-Object{"LDPlayer $_"}) -join ', ')}
        
        
        $policyPath=Join-Path $Record.RunDirectory 'loading-policy.json'
        if([IO.File]::Exists($policyPath)){
            try{
                $policy=ConvertFrom-Json ([IO.File]::ReadAllText($policyPath))
                if($policy.Available){$text+="`r`nLoading limit: $($policy.Limit)  |  Reserved slots: $($policy.ActiveCount)";if($policy.Dynamic){$text+="  |  Running: $($policy.RunningCount)"}}
                else{$text+="`r`nRunning count unavailable. New loading actions are waiting."}
                $gate=Read-DynamicLaunchGate $Record.RunDirectory
                if($gate){$text+="`r`nWaiting for LDPlayer $($gate.Id) to open before another emulator starts."}
            }catch{}
        }
        Set-LauncherUiProperty $Ui.Workers Text $text
    }catch{Update-LauncherEndpointUi -Running:$true -Unavailable;Set-LauncherUiProperty $Ui.Workers Text 'Workers: waiting for live assignments...'}
}

function Update-LauncherUi {
    Complete-LauncherUiRenewal
    if($Ui.RenewTask){return}
    Complete-LauncherUiAccountForm
    if($Ui.AccountFormTask){return}

    Complete-LauncherUiWindowArrangement
    Complete-LauncherUiForceClose
    if($Ui.OutputSink){Add-LauncherUiLog ($Ui.OutputSink.Drain())}
    $ownRunning=$Ui.Process -and -not $Ui.Process.HasExited
    $busy=[bool]($ownRunning -or (-not $Ui.ExportTask -and -not $Ui.ImportTask -and (Test-LauncherRunning $Ui.Directory)))
    $forceBusy=[bool]($Ui.ForceClosePending -or $Ui.ForceCloseTask)
    if($busy -and -not $Ui.LastWasBusy){$null=$Ui.Settings.EndEdit()}
    Set-LauncherUiProperty $Ui.Settings ReadOnly ([bool]($busy -or $forceBusy))
    Set-LauncherUiProperty $Ui.ServerLinks ReadOnly ([bool]($busy -or $forceBusy))
    if($Ui.EndpointProxy){Set-LauncherUiProperty $Ui.EndpointProxy ReadOnly ([bool]($busy -or $forceBusy))}
    foreach($name in @('SkipRepair','Save','Reload','Reset','ResetCount')){Set-LauncherUiProperty $Ui[$name] Enabled (-not $busy -and -not $forceBusy)}
    Set-LauncherUiProperty $Ui.ForceClose Enabled (-not $forceBusy)
    Set-LauncherUiProperty $Ui.StopClose Enabled (-not $forceBusy)
    Set-LauncherUiProperty $Ui.CloseEmulators Enabled (-not $forceBusy)
    if($forceBusy){$closeButton=if($Ui.CloseInstances -and $Ui.CloseWithoutApps){$Ui.CloseEmulators}elseif($Ui.CloseInstances){$Ui.StopClose}else{$Ui.ForceClose};Set-LauncherUiProperty $closeButton Text $(if($Ui.ForceCloseTask){'Closing LDPlayer...'}else{'Waiting for stop...'})}
    Set-LauncherUiProperty $Ui.Stop Enabled ([bool]($(if($Ui.CloseInstances -and $forceBusy){-not $Ui.CloseCancelRequested}else{$busy -and -not $Ui.StopPending})))
    $canStart=-not $busy -and -not $forceBusy
    try{
        $savedSettings=Read-LauncherUiConfig $Ui.ConfigPath
        if($busy -or $Ui.LastWasBusy){
            foreach($row in $Ui.Settings.Rows){if($row.Tag -ceq 'ExcludedLdPlayerIds' -and [string]$row.Cells[1].Value -cne [string]$savedSettings.ExcludedLdPlayerIds){$row.Cells[1].Value=[string]$savedSettings.ExcludedLdPlayerIds}}
        }
        if($busy){Set-LauncherUiProperty $Ui.SkipRepair Checked ([bool]($savedSettings.SkipRepairNextStart -eq '1'))}
        $backup=Resolve-LauncherRecoverySource -Settings $savedSettings -Directory $Ui.Directory
        $backupText=''
        Set-LauncherUiProperty $Ui.Backup Text $backupText
        Set-LauncherUiProperty $Ui.Backup ForeColor ([Drawing.Color]::FromArgb(135,211,159))
    }catch{
        Set-LauncherUiProperty $Ui.Backup Text $_.Exception.Message
        Set-LauncherUiProperty $Ui.Backup ForeColor ([Drawing.Color]::FromArgb(255,135,140))
        $canStart=$false
    }
    try{if(-not $Ui.ImportTask){Assert-LauncherResetNotPending $Ui.Directory}}catch{
        $canStart=$false
        if(-not $busy){Set-LauncherUiProperty $Ui.Backup Text $_.Exception.Message;Set-LauncherUiProperty $Ui.Backup ForeColor ([Drawing.Color]::FromArgb(255,135,140))}
    }
    $resetBusy=$busy -and $Ui.Operation -eq 'Reset'
    Set-LauncherUiProperty $Ui.Arrange Enabled (-not $resetBusy -and -not $Ui.ArrangeTask -and -not $forceBusy)
    if($Ui.InstancesPerRow){Set-LauncherUiProperty $Ui.InstancesPerRow Enabled (-not $resetBusy -and -not $Ui.ArrangeTask -and -not $forceBusy)}
    if($Ui.ArrangeTask){Set-LauncherUiProperty $Ui.Reset Enabled $false;$canStart=$false}
    $canChooseGroup=$canStart
    Update-LauncherPlaceIdControls
    if($canStart){$canStart=Test-LauncherPiaUiReady}
    Set-LauncherUiProperty $Ui.Start Enabled ([bool]$canStart)
    if($Ui.PiaGroup){Set-LauncherUiProperty $Ui.PiaGroup Enabled ([bool]($canChooseGroup -and -not $Ui.PiaGroupsUnavailable))}
    if($Ui.PiaRefresh){Set-LauncherUiProperty $Ui.PiaRefresh Enabled ([bool]$canChooseGroup)}
    if($Ui.LaunchMode){Set-LauncherUiProperty $Ui.LaunchMode Enabled ([bool]$canChooseGroup)}
    if($Ui.GroupServerLink){Set-LauncherUiProperty $Ui.GroupServerLink ReadOnly ([bool]($busy -or $forceBusy -or $Ui.ExportTask -or $Ui.ImportTask))}
    if($Ui.ServerGroup){Set-LauncherUiProperty $Ui.ServerGroup Enabled ([bool]($canChooseGroup -and -not (Test-LauncherUiVpnOnly)));if($canChooseGroup){Update-LauncherServerGroupChoices}}
    $status=if($forceBusy){$(if($Ui.CloseCancelRequested){'Cancelling instance shutdown - waiting for the current safe step...'}elseif($Ui.ForceCloseTask){if($Ui.CloseInstances){'Closing apps and running LDPlayer instances...'}else{'Force closing LDPlayer processes...'}}else{'Waiting for current operations to stop before closing LDPlayer...'})}elseif($Ui.StopPending -and $busy){'Stopping - waiting for the current operation to finish...'}elseif($resetBusy){'Resetting emulators - settings are locked'}elseif($busy){'Running - settings are locked'}else{'Stopped - settings can be changed'}
    Set-LauncherUiProperty $Ui.Status Text $status
    Set-LauncherUiProperty $Ui.Status ForeColor $(if($busy){[Drawing.Color]::FromArgb(135,211,159)}else{[Drawing.Color]::FromArgb(153,169,190)})
    $record=Read-LauncherRunRecord $Ui.Directory
    Update-LauncherUiWorkerStatus -Running $busy -Record $record
    if($resetBusy){Set-LauncherUiProperty $Ui.Progress Text 'Reset in progress. Stop waits for the current disk operation to finish.'}
    elseif($busy -and $record){
        Set-LauncherUiProperty $Ui.Progress Text $(if($Ui.VpnOnlyRun){'VPN only: connect PIA, then reopen closed emulators; root OFF.'}else{'Session backups; Roblox endpoint and local readiness marker; root OFF.'}) 
    }elseif(-not $busy){Set-LauncherUiProperty $Ui.Progress Text ''}
    if($Ui.LastWasBusy -and -not $busy){
        if($Ui.Tabs){$Ui.Tabs.SelectedTab=$Ui.SettingsTab}
        $Ui.StopPending=$false
        if($Ui.OutputSink){Add-LauncherUiLog ($Ui.OutputSink.Drain());$Ui.OutputSink.Dispose();$Ui.OutputSink=$null}
        if($Ui.Process){$Ui.LastExitCode=$Ui.Process.ExitCode;$Ui.Process.Dispose();$Ui.Process=$null}
        if($Ui.Operation -eq 'Reset'){
            $Ui.AccountsFingerprint=''
            if($Ui.LastExitCode -eq 0){Add-LauncherUiLog "Reset finished. Use Start tool when ready.`r`n"}
            else{Add-LauncherUiLog "Copy creation did not finish. Keep LDPlayer 0, remove partial copies manually, then use Reset emulators again. No emulator was deleted by this reset.`r`n"}
        }else{Add-LauncherUiLog "Tool stopped. You can start it again.`r`n"}
        if($savedSettings){
            Set-LauncherUiProperty $Ui.SkipRepair Checked ([bool]($savedSettings.SkipRepairNextStart -eq '1'))
        }
        Read-LauncherUiAccounts
        if($Ui.CloseWhenStopped -and -not $forceBusy){$Ui.Timer.Stop();$Ui.Form.Close();return}
    }
    $Ui.LastWasBusy=$busy
    if(([datetime]::UtcNow-$Ui.LastAccountRefresh).TotalSeconds -ge 3){Read-LauncherUiAccounts;$Ui.LastAccountRefresh=[datetime]::UtcNow}
    Update-LauncherTemplateWarningUi
    Update-DiskBackupWarningUi
    Update-LauncherUiAppDataExport
    Set-LauncherUiProperty $Ui.AccountForm Enabled ([bool]($Ui.AccountFormTask -or (-not $busy -and -not $Ui.ForceClosePending -and -not $Ui.ForceCloseTask -and -not $Ui.ExportTask -and -not $Ui.ImportTask -and -not $resetBusy)))
    Update-LauncherPiaCaptureToggle
    Set-LauncherUiProperty $Ui.PiaCaptureCurrent Enabled ([bool](-not $busy -and -not $forceBusy -and -not $Ui.AccountFormTask -and -not $Ui.ExportTask -and -not $Ui.ImportTask))

    Set-LauncherUiProperty $Ui.Renew Enabled ([bool](-not $busy -and -not $forceBusy -and -not $Ui.AccountFormTask -and -not $Ui.ExportTask -and -not $Ui.ImportTask -and -not $Ui.ArrangeTask))
}

function Initialize-LauncherDarkControls {
    if('LauncherDarkTabs' -as [type]){return}
    Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing -WarningAction SilentlyContinue -TypeDefinition @'
using System.Drawing;
using System.Windows.Forms;
public sealed class LauncherDarkTabs : TabControl {
    public LauncherDarkTabs(){SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer|ControlStyles.ResizeRedraw,true);}
    protected override void OnPaint(PaintEventArgs e){
        Color background=Color.FromArgb(18,23,31);e.Graphics.Clear(background);
        for(int i=0;i<TabCount;i++){
            Rectangle r=GetTabRect(i);bool selected=i==SelectedIndex;
            using(var b=new SolidBrush(selected?Color.FromArgb(25,32,44):background))e.Graphics.FillRectangle(b,r);
            TextRenderer.DrawText(e.Graphics,TabPages[i].Text,Font,r,selected?ForeColor:Color.FromArgb(153,169,190),TextFormatFlags.HorizontalCenter|TextFormatFlags.VerticalCenter);
            if(selected)using(var b=new SolidBrush(Color.FromArgb(76,140,240)))e.Graphics.FillRectangle(b,r.Left,r.Bottom-3,r.Width,3);
        }
    }
    protected override void OnSelectedIndexChanged(System.EventArgs e){base.OnSelectedIndexChanged(e);Invalidate();}
}
public sealed class LauncherDarkButton : Button {
    protected override void OnPaint(PaintEventArgs e){
        if(Enabled){base.OnPaint(e);return;}
        e.Graphics.Clear(BackColor);
        using(var p=new Pen(Color.FromArgb(42,53,70)))e.Graphics.DrawRectangle(p,0,0,Width-1,Height-1);
        TextRenderer.DrawText(e.Graphics,Text,Font,ClientRectangle,Color.FromArgb(115,132,155),TextFormatFlags.HorizontalCenter|TextFormatFlags.VerticalCenter);
    }
}
'@
}

function Update-LauncherUiToolbarHeight {
    if(-not $Ui.Toolbar -or -not $Ui.MainLayout){return}
    $width=[math]::Max(1,$Ui.Toolbar.ClientSize.Width-4);$height=8
    foreach($row in @($Ui.ToolbarRows)){
        $row.MinimumSize=[Drawing.Size]::new($width,0);$row.MaximumSize=[Drawing.Size]::new($width,0);$row.Width=$width;$row.PerformLayout()
        $preferred=$row.GetPreferredSize([Drawing.Size]::new($width,0));$row.Height=$preferred.Height;$height+=$preferred.Height
    }
    $height=[math]::Max(74,$height)
    if($Ui.MainLayout.RowStyles[0].Height -ne $height){$Ui.MainLayout.RowStyles[0].Height=$height}
}

function Set-LauncherUiDarkTheme {
    param($Control)
    $background=[Drawing.Color]::FromArgb(18,23,31);$surface=[Drawing.Color]::FromArgb(25,32,44);$raised=[Drawing.Color]::FromArgb(34,44,60)
    $text=[Drawing.Color]::FromArgb(225,232,242);$muted=[Drawing.Color]::FromArgb(153,169,190);$border=[Drawing.Color]::FromArgb(52,66,88)
    $Control.BackColor=$background;$Control.ForeColor=$text
    foreach($child in $Control.Controls){Set-LauncherUiDarkTheme $child}
    if($Control -is [Windows.Forms.Button]){
        $Control.FlatStyle='Flat';$Control.UseVisualStyleBackColor=$false;$Control.BackColor=$raised
        $Control.FlatAppearance.BorderColor=$border;$Control.FlatAppearance.MouseOverBackColor=[Drawing.Color]::FromArgb(43,59,81);$Control.FlatAppearance.MouseDownBackColor=[Drawing.Color]::FromArgb(49,78,119)
        if($Control -eq $Ui.Start){$Control.BackColor=[Drawing.Color]::FromArgb(37,84,148);$Control.FlatAppearance.BorderColor=[Drawing.Color]::FromArgb(76,140,240)}
        elseif($Control -eq $Ui.ForceClose){$Control.BackColor=[Drawing.Color]::FromArgb(67,33,44);$Control.ForeColor=[Drawing.Color]::FromArgb(255,185,191);$Control.FlatAppearance.BorderColor=[Drawing.Color]::FromArgb(119,56,72)}
        elseif($Control -eq $Ui.StopClose){$Control.BackColor=[Drawing.Color]::FromArgb(71,52,32);$Control.ForeColor=[Drawing.Color]::FromArgb(255,216,151)}
    }elseif($Control -is [Windows.Forms.DataGridView]){
        $Control.BackgroundColor=$surface;$Control.GridColor=[Drawing.Color]::FromArgb(40,50,65);$Control.EnableHeadersVisualStyles=$false
        $Control.DefaultCellStyle.BackColor=$surface;$Control.DefaultCellStyle.ForeColor=$text;$Control.DefaultCellStyle.SelectionBackColor=[Drawing.Color]::FromArgb(49,78,119);$Control.DefaultCellStyle.SelectionForeColor=$text
        $Control.AlternatingRowsDefaultCellStyle.BackColor=[Drawing.Color]::FromArgb(22,29,40)
        $Control.ColumnHeadersDefaultCellStyle.BackColor=$raised;$Control.ColumnHeadersDefaultCellStyle.ForeColor=$text;$Control.ColumnHeadersDefaultCellStyle.SelectionBackColor=$raised
        $Control.ColumnHeadersBorderStyle='Single';$Control.ColumnHeadersHeight=32
    }elseif($Control -is [Windows.Forms.TextBoxBase] -or $Control -is [Windows.Forms.NumericUpDown]){
        $Control.BackColor=$surface;$Control.ForeColor=$text
        if($Control -is [Windows.Forms.RichTextBox]){$Control.BackColor=[Drawing.Color]::FromArgb(12,17,24)}
    }elseif($Control -is [Windows.Forms.TabPage]){$Control.UseVisualStyleBackColor=$false}
    elseif($Control -is [Windows.Forms.TabControl]){
        $Control.DrawMode='OwnerDrawFixed';$Control.Padding=[Drawing.Point]::new(18,7)
        $Control.Add_DrawItem({
            param($sender,$event)
            $selected=$event.Index -eq $sender.SelectedIndex
            $brush=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(18,23,31))
            try{$event.Graphics.FillRectangle($brush,$event.Bounds)}finally{$brush.Dispose()}
            $color=if($selected){[Drawing.Color]::FromArgb(225,232,242)}else{[Drawing.Color]::FromArgb(153,169,190)}
            [Windows.Forms.TextRenderer]::DrawText($event.Graphics,$sender.TabPages[$event.Index].Text,$sender.Font,$event.Bounds,$color,([Windows.Forms.TextFormatFlags]::HorizontalCenter -bor [Windows.Forms.TextFormatFlags]::VerticalCenter))
            if($selected){$brush=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(76,140,240));try{$event.Graphics.FillRectangle($brush,$event.Bounds.Left,$event.Bounds.Bottom-3,$event.Bounds.Width,3)}finally{$brush.Dispose()}}
        })
    }elseif($Control -is [Windows.Forms.Label] -and $Control -ne $Ui.Title){$Control.ForeColor=$muted}
}

function Show-LauncherUi {
    param([string]$LauncherPath)
    Add-Type -AssemblyName System.Windows.Forms,System.Drawing
    Initialize-LauncherDarkControls
    [Windows.Forms.Application]::EnableVisualStyles()
    $script:Ui=@{LauncherPath=$LauncherPath;Directory=[IO.Path]::GetDirectoryName($LauncherPath);Process=$null;LastWasBusy=$false;StopPending=$false;CloseWhenStopped=$false;RefreshingAccounts=$false;LastAccountRefresh=[datetime]::MinValue;OutputSink=$null;LastExitCode=0}
    $Ui.LogArchivePath=Join-Path ([IO.Path]::GetTempPath()) ('launcher-live-log-'+[guid]::NewGuid().ToString('N')+'.txt')
    $Ui.LogArchiveWriter=[IO.StreamWriter]::new($Ui.LogArchivePath,$false,[Text.UTF8Encoding]::new($false))
    $Ui.ConfigPath=(Get-LauncherConfigPath $Ui.Directory)
    $form=New-Object Windows.Forms.Form;$Ui.Form=$form
    $form.Text='launcher';$form.StartPosition='CenterScreen';$form.Size=[Drawing.Size]::new(1160,900);$form.MinimumSize=[Drawing.Size]::new(950,750)
    $form.Font=[Drawing.Font]::new('Segoe UI',10);$form.BackColor=[Drawing.Color]::White
    $layout=New-Object Windows.Forms.TableLayoutPanel;$Ui.MainLayout=$layout;$layout.Dock='Fill';$layout.ColumnCount=1;$layout.RowCount=4
    $null=$layout.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new([Windows.Forms.SizeType]::Percent,100))
    $null=$layout.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::Absolute,110))
    $null=$layout.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::Absolute,282))
    $null=$layout.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::Percent,100))
    $null=$layout.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::Absolute,28))
    $layout.Padding=[Windows.Forms.Padding]::new(14);$form.Controls.Add($layout)
    $top=New-Object Windows.Forms.TableLayoutPanel;$top.Dock='Fill';$top.ColumnCount=2;$top.RowCount=1
    $null=$top.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new([Windows.Forms.SizeType]::Absolute,130));$null=$top.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new([Windows.Forms.SizeType]::Percent,100))
    $brand=New-Object Windows.Forms.Panel;$brand.Dock='Fill';$top.Controls.Add($brand,0,0)
    $title=New-Object Windows.Forms.Label;$Ui.Title=$title;$title.Text='launcher';$title.Font=[Drawing.Font]::new('Segoe UI',14,[Drawing.FontStyle]::Bold);$title.AutoSize=$true;$title.Location=[Drawing.Point]::new(0,7);$brand.Controls.Add($title)
    $subtitle=New-Object Windows.Forms.Label;$subtitle.Text='Emulator control';$subtitle.AutoSize=$true;$subtitle.Location=[Drawing.Point]::new(3,43);$brand.Controls.Add($subtitle)
    $actions=New-Object Windows.Forms.FlowLayoutPanel;$Ui.Toolbar=$actions;$actions.Dock='Fill';$actions.WrapContents=$true;$top.Controls.Add($actions,1,0)
    foreach($entry in @(@('Start','Start'),@('Stop','Stop'),@('Save','Save settings'),@('Reload','Reload'),@('Reset','Reset emulators'))){
        if($entry[0] -eq 'Reset'){continue}
        $width=switch($entry[0]){'Start'{108};'Stop'{100};'Save'{124};default{88}}
        $button=New-Object LauncherDarkButton;$button.Text=$entry[1];$button.Size=[Drawing.Size]::new($width,36);$button.Margin=[Windows.Forms.Padding]::new(0,4,8,4);$Ui[$entry[0]]=$button;$actions.Controls.Add($button)
        if($entry[0] -eq 'Start'){$Ui.ServerGroup=New-LauncherServerGroupControl;$actions.Controls.Add($Ui.ServerGroup);$Ui.PiaGroup=New-LauncherPiaGroupControl $actions;$Ui.LaunchMode=New-LauncherLaunchModeControl $actions}
        if($entry[0] -eq 'Stop'){$stopClose=New-Object LauncherDarkButton;$Ui.StopClose=$stopClose;$stopClose.Text='Stop and close instances';$stopClose.Size=[Drawing.Size]::new(190,36);$stopClose.Margin=[Windows.Forms.Padding]::new(0,4,8,4);$actions.Controls.Add($stopClose)}
    }
    $reset=New-Object LauncherDarkButton;$Ui.Reset=$reset;$reset.Text='Reset emulators';$reset.Size=[Drawing.Size]::new(134,30)
    $resetCount=New-Object Windows.Forms.NumericUpDown;$Ui.ResetCount=$resetCount;$resetCount.Minimum=0;$resetCount.Maximum=1000;$resetCount.Value=15;$resetCount.Visible=$false
    $layout.Controls.Add($top,0,0)
    $policy=New-Object Windows.Forms.Panel;$policy.Dock='Fill'
    $forceClose=New-Object LauncherDarkButton;$Ui.ForceClose=$forceClose;$forceClose.Text='Force close LDPlayer';$forceClose.Size=[Drawing.Size]::new(180,32);$forceClose.Location=[Drawing.Point]::new(($policy.ClientSize.Width-180),0);$forceClose.Anchor='Top,Right';$policy.Controls.Add($forceClose)
    ;
    ;;;;
    $skipRepair=New-Object Windows.Forms.CheckBox;$Ui.SkipRepair=$skipRepair;$skipRepair.Text='Skip Repair all on next Start (one use)';$skipRepair.AutoSize=$true;$skipRepair.Location=[Drawing.Point]::new(0,5);$policy.Controls.Add($skipRepair)
    $arrange=New-Object LauncherDarkButton;$Ui.Arrange=$arrange;$arrange.Text='Arrange windows';$arrange.Size=[Drawing.Size]::new(160,32);$arrange.Location=[Drawing.Point]::new(($policy.ClientSize.Width-348),0);$arrange.Anchor='Top,Right';$policy.Controls.Add($arrange)
    $arrangeStatus=New-Object Windows.Forms.Label;$Ui.ArrangeStatus=$arrangeStatus;$arrangeStatus.Size=[Drawing.Size]::new(348,24);$arrangeStatus.Location=[Drawing.Point]::new(($policy.ClientSize.Width-348),67);$arrangeStatus.Anchor='Top,Right';$arrangeStatus.TextAlign='MiddleRight';$arrangeStatus.AutoEllipsis=$true;$policy.Controls.Add($arrangeStatus)
    $arrange.Add_Click({try{Start-LauncherUiWindowArrangement}catch{Set-LauncherUiProperty $Ui.ArrangeStatus Text $_.Exception.Message;Set-LauncherUiProperty $Ui.ArrangeStatus ForeColor ([Drawing.Color]::FromArgb(255,135,140))}})
    $progress=New-Object Windows.Forms.Label;$Ui.Progress=$progress;$progress.AutoSize=$true;$progress.Location=[Drawing.Point]::new(0,43);$policy.Controls.Add($progress)
    $backupLabel=New-Object Windows.Forms.Label;$Ui.Backup=$backupLabel;$backupLabel.AutoSize=$true;$backupLabel.Location=[Drawing.Point]::new(0,69);$policy.Controls.Add($backupLabel)
    $endpoint=New-Object Windows.Forms.Label;$Ui.EndpointStatus=$endpoint
    $endpoint.Location=[Drawing.Point]::new(0,92);$endpoint.Size=[Drawing.Size]::new([math]::Max(100,$policy.ClientSize.Width),20)
    $endpoint.Font=[Drawing.Font]::new('Segoe UI',9);$endpoint.Anchor='Top,Left,Right';$endpoint.AutoEllipsis=$true
    $endpoint.Text='Roblox endpoint: stopped';$policy.Controls.Add($endpoint)
    $Ui.EndpointTip=New-Object Windows.Forms.ToolTip
    $workerDisplay=New-Object Windows.Forms.TextBox;$Ui.Workers=$workerDisplay
    $workerDisplay.ReadOnly=$true;$workerDisplay.Multiline=$true;$workerDisplay.WordWrap=$true;$workerDisplay.ScrollBars='Vertical'
    $workerDisplay.BorderStyle='None';$workerDisplay.BackColor=[Drawing.Color]::White;$workerDisplay.ForeColor=[Drawing.Color]::FromArgb(218,226,238)
    $workerDisplay.Location=[Drawing.Point]::new(0,116);$workerDisplay.Size=[Drawing.Size]::new([math]::Max(100,$policy.ClientSize.Width),60)
    $workerDisplay.Anchor='Top,Left,Right';$workerDisplay.TabStop=$false;$workerDisplay.Text='Workers: stopped';$policy.Controls.Add($workerDisplay)
    $statusLabel=New-Object Windows.Forms.Label;$statusLabel.Text='LDPlayer status (latest checks)';$statusLabel.AutoSize=$true;$statusLabel.Location=[Drawing.Point]::new(0,184);$policy.Controls.Add($statusLabel)
    $emulatorStatuses=New-Object Windows.Forms.TextBox;$Ui.EmulatorStatuses=$emulatorStatuses
    $emulatorStatuses.ReadOnly=$true;$emulatorStatuses.Multiline=$true;$emulatorStatuses.WordWrap=$true;$emulatorStatuses.ScrollBars='Vertical'
    $emulatorStatuses.BorderStyle='FixedSingle';$emulatorStatuses.BackColor=[Drawing.Color]::White;$emulatorStatuses.ForeColor=[Drawing.Color]::FromArgb(218,226,238)
    $emulatorStatuses.Location=[Drawing.Point]::new(0,207);$emulatorStatuses.Size=[Drawing.Size]::new([math]::Max(100,$policy.ClientSize.Width),66)
    $emulatorStatuses.Anchor='Top,Left,Right';$emulatorStatuses.TabStop=$false;$emulatorStatuses.Text='Monitoring stopped';$policy.Controls.Add($emulatorStatuses)
    $layout.Controls.Add($policy,0,1)
    $tabs=New-Object LauncherDarkTabs;$Ui.Tabs=$tabs;$tabs.Dock='Fill';$layout.Controls.Add($tabs,0,2)
    $settingsTab=New-Object Windows.Forms.TabPage;$Ui.SettingsTab=$settingsTab;$settingsTab.Text='Settings';$tabs.TabPages.Add($settingsTab)
    $grid=New-Object Windows.Forms.DataGridView;$Ui.Settings=$grid
    Enable-LauncherGridBuffering $grid
    $grid.Dock='Fill';$grid.AllowUserToAddRows=$false;$grid.AllowUserToDeleteRows=$false;$grid.RowHeadersVisible=$false;$grid.BackgroundColor=[Drawing.Color]::White;$grid.BorderStyle='None';$grid.AutoSizeColumnsMode='Fill'
    $null=$grid.Columns.Add('Setting','Setting');$null=$grid.Columns.Add('Value','Value');$grid.Columns[0].ReadOnly=$true;$grid.Columns[0].FillWeight=35;$grid.Columns[1].FillWeight=65
    $grid.AllowUserToResizeColumns=$false;$grid.AllowUserToResizeRows=$false;$grid.AutoSizeRowsMode='AllCells';$grid.DefaultCellStyle.WrapMode='True';$grid.RowTemplate.MinimumHeight=28;$grid.EditMode='EditProgrammatically'
    foreach($column in $grid.Columns){$column.SortMode='NotSortable'}
    $settingsLayout=New-Object Windows.Forms.TableLayoutPanel;$settingsLayout.Dock='Fill';$settingsLayout.ColumnCount=1;$settingsLayout.RowCount=2
    $null=$settingsLayout.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new([Windows.Forms.SizeType]::Percent,100))
    $null=$settingsLayout.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::AutoSize));$null=$settingsLayout.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::Percent,100));$settingsTab.Controls.Add($settingsLayout)
    $linkPanel=New-Object Windows.Forms.TableLayoutPanel;$linkPanel.Dock='Top';$linkPanel.AutoSize=$true;$linkPanel.ColumnCount=1;$linkPanel.RowCount=8
    $null=$linkPanel.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new([Windows.Forms.SizeType]::Percent,100))
    $linkLabel=New-Object Windows.Forms.Label;$linkLabel.Text='Server links';$linkLabel.AutoSize=$true;$linkPanel.Controls.Add($linkLabel,0,0)
    $linksInput=New-Object Windows.Forms.TextBox;$Ui.ServerLinks=$linksInput;$linksInput.Multiline=$true;$linksInput.AcceptsReturn=$true;$linksInput.WordWrap=$true;$linksInput.ScrollBars='Vertical';$linksInput.Dock='Top';$linksInput.Height=48;$linksInput.MaxLength=1048576;$linkPanel.Controls.Add($linksInput,0,1)
    $linkCount=New-Object Windows.Forms.Label;$Ui.LinkCount=$linkCount;$linkCount.AutoSize=$true;$linkCount.Margin=[Windows.Forms.Padding]::new(3,3,3,10);$linkCount.ForeColor=[Drawing.Color]::FromArgb(153,169,190);$linkPanel.Controls.Add($linkCount,0,7)
    $proxyInput=New-Object Windows.Forms.TextBox;$Ui.EndpointProxy=$proxyInput;$proxyInput.Dock='Top';$proxyInput.MaxLength=8192;$proxyInput.Margin=[Windows.Forms.Padding]::new(3,5,3,0);$linkPanel.Controls.Add($proxyInput,0,2)
    $proxyLabel=New-Object Windows.Forms.Label;$proxyLabel.Text='Roblox endpoint proxy (optional): login:password@hostname:port';$proxyLabel.AutoSize=$true;$proxyLabel.Margin=[Windows.Forms.Padding]::new(3,3,3,5);$linkPanel.Controls.Add($proxyLabel,0,3)
    $groupLinkLabel=New-Object Windows.Forms.Label;$groupLinkLabel.Text='Server link for selected group';$groupLinkLabel.AutoSize=$true;$groupLinkLabel.Margin=[Windows.Forms.Padding]::new(3,8,3,3);$linkPanel.Controls.Add($groupLinkLabel,0,5)
    $groupLinkInput=New-Object Windows.Forms.TextBox;$Ui.GroupServerLink=$groupLinkInput;$groupLinkInput.Dock='Top';$groupLinkInput.MaxLength=8192;$groupLinkInput.Margin=[Windows.Forms.Padding]::new(3,3,3,8);$linkPanel.Controls.Add($groupLinkInput,0,6)

    $placePanel=[Windows.Forms.FlowLayoutPanel]::new();$placePanel.Dock='Top';$placePanel.AutoSize=$true;$placePanel.WrapContents=$true;$placePanel.Margin=[Windows.Forms.Padding]::new(3,6,3,3)
    $usePlace=[Windows.Forms.CheckBox]::new();$usePlace.Text='All emulators: join by Place ID';$usePlace.AutoSize=$true;$usePlace.Margin=[Windows.Forms.Padding]::new(0,5,8,3);$Ui.UsePlaceId=$usePlace;$placePanel.Controls.Add($usePlace)
    $placeInput=[Windows.Forms.TextBox]::new();$placeInput.Width=180;$placeInput.MaxLength=19;$placeInput.AccessibleName='Place ID for All emulators and Games plus VPN';$Ui.PlaceId=$placeInput;$placePanel.Controls.Add($placeInput)
    $placeHint=[Windows.Forms.Label]::new();$placeHint.Text='Public server; Games + VPN only';$placeHint.AutoSize=$true;$placeHint.Margin=[Windows.Forms.Padding]::new(6,5,0,3);$placePanel.Controls.Add($placeHint)
    $usePlace.Add_CheckedChanged({Update-LauncherPlaceIdControls});$linkPanel.Controls.Add($placePanel,0,4)
    $settingsLayout.Controls.Add($linkPanel,0,0);$settingsLayout.Controls.Add($grid,0,1)
    Initialize-LauncherSettingsScroll $settingsLayout $linkPanel $grid $settingsTab
    $linksInput.Add_TextChanged({Update-LauncherUiInputSizes -Part Links});$linksInput.Add_SizeChanged({Update-LauncherUiInputSizes -Part Links})
    $grid.Add_CellDoubleClick({param($sender,$event) if($event.RowIndex -ge 0 -and $event.ColumnIndex -eq 1 -and -not $Ui.Settings.ReadOnly){$null=$Ui.Settings.BeginEdit($true)}})
    $grid.Add_EditingControlShowing({param($sender,$event) $event.Control.remove_TextChanged($Ui.ResizeEditorHandler);$event.Control.add_TextChanged($Ui.ResizeEditorHandler);Update-LauncherUiInputSizes -Part Setting})
    $Ui.ResizeEditorHandler=[EventHandler]{Update-LauncherUiInputSizes -Part Setting}
    $grid.Add_CellEndEdit({param($sender,$event) if($event.RowIndex -ge 0){$Ui.Settings.Rows[$event.RowIndex].MinimumHeight=28;$Ui.Settings.AutoResizeRow($event.RowIndex)}})
    $accountsTab=New-Object Windows.Forms.TabPage;$accountsTab.Text='Emulator backups';$tabs.TabPages.Add($accountsTab)
    $accountLayout=New-Object Windows.Forms.TableLayoutPanel;$accountLayout.Dock='Fill';$accountLayout.ColumnCount=1;$accountLayout.RowCount=3
    $null=$accountLayout.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::Percent,100));$null=$accountLayout.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::Absolute,0));$null=$accountLayout.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::Absolute,54));$accountsTab.Controls.Add($accountLayout)
    $accounts=New-Object Windows.Forms.DataGridView;$Ui.Accounts=$accounts
    Enable-LauncherGridBuffering $accounts
    $accounts.Dock='Fill';$accounts.ReadOnly=$true;$accounts.AllowUserToAddRows=$false;$accounts.AllowUserToDeleteRows=$false;$accounts.RowHeadersVisible=$false;$accounts.MultiSelect=$false;$accounts.SelectionMode='FullRowSelect';$accounts.AutoSizeColumnsMode='Fill';$accounts.BackgroundColor=[Drawing.Color]::White;$accounts.BorderStyle='None'
    $accounts.AllowUserToResizeColumns=$false;$accounts.AllowUserToResizeRows=$false;$accounts.AutoSizeRowsMode='AllCells';$accounts.DefaultCellStyle.WrapMode='True'
    foreach($column in @(@('Id','Emulator',10),@('Package','App package',24),@('Local','Snapshot size',18),@('App','Last saved (UTC)',15),@('Status','Status',20),@('Message','Details',45))){$index=$accounts.Columns.Add($column[0],$column[1]);$accounts.Columns[$index].FillWeight=$column[2]}
    $accountLayout.Controls.Add($accounts,0,0)
    ;;
    ;
    ;;;;
    ;;;;;;
    ;;;;;
    ;;;;;
    ;
    
    $hint=New-Object Windows.Forms.Label;$Ui.AppDataHint=$hint;$hint.Dock='Fill';$hint.Padding=[Windows.Forms.Padding]::new(2,7,2,0);$hint.ForeColor=[Drawing.Color]::FromArgb(153,169,190);$accountLayout.Controls.Add($hint,0,2)
    $logTab=New-Object Windows.Forms.TabPage;$logTab.Text='Live log';$Ui.LogTab=$logTab;$tabs.TabPages.Add($logTab)
    $logPanel=New-Object Windows.Forms.GroupBox;$logPanel.Text='Live log';$logPanel.Dock='Fill';$logPanel.Padding=[Windows.Forms.Padding]::new(7);$logTab.Controls.Add($logPanel)
    $logLayout=New-Object Windows.Forms.TableLayoutPanel;$logLayout.Dock='Fill';$logLayout.ColumnCount=1;$logLayout.RowCount=2
    $null=$logLayout.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::Absolute,38));$null=$logLayout.RowStyles.Add([Windows.Forms.RowStyle]::new([Windows.Forms.SizeType]::Percent,100));$logPanel.Controls.Add($logLayout)
    $logTools=New-Object Windows.Forms.FlowLayoutPanel;$logTools.Dock='Fill';$logTools.WrapContents=$false;$logLayout.Controls.Add($logTools,0,0)
    $copyAll=New-Object Windows.Forms.Button;$Ui.CopyLiveLog=$copyAll;$copyAll.Text='Copy all live logs';$copyAll.AutoSize=$true;$logTools.Controls.Add($copyAll)
    Initialize-LauncherLogSelectionControl $logTools
    $copyStatus=New-Object Windows.Forms.Label;$Ui.LogCopyStatus=$copyStatus;$copyStatus.AutoSize=$true;$copyStatus.Margin=[Windows.Forms.Padding]::new(8,7,0,0);$copyStatus.ForeColor=[Drawing.Color]::FromArgb(153,169,190);$logTools.Controls.Add($copyStatus)
    $log=New-Object Windows.Forms.RichTextBox;$Ui.Log=$log;$log.Dock='Fill';$log.ReadOnly=$true;$log.Font=[Drawing.Font]::new('Consolas',10);$log.BackColor=[Drawing.Color]::FromArgb(25,29,35);$log.ForeColor=[Drawing.Color]::Gainsboro;$log.BorderStyle='None';$logLayout.Controls.Add($log,0,1)
    $copyAll.Add_Click({try{Copy-LauncherUiLiveLog}catch{Set-LauncherUiProperty $Ui.LogCopyStatus Text $_.Exception.Message}})
    $status=New-Object Windows.Forms.Label;$Ui.Status=$status;$status.Dock='Fill';$status.Padding=[Windows.Forms.Padding]::new(2,4,0,0);$layout.Controls.Add($status,0,3)
    $Ui.Start.Add_Click({try{Start-LauncherUiRun}catch{Add-LauncherUiLog ($_.Exception.Message+"`r`n");[Windows.Forms.MessageBox]::Show($_.Exception.Message,'Could not start',[Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Warning)|Out-Null}})
    $Ui.Stop.Add_Click({try{Stop-LauncherUiRun;Update-LauncherUi}catch{[Windows.Forms.MessageBox]::Show('The stop request could not be sent. Try again.','Stop tool')|Out-Null}})
    $stopClose.Add_Click({try{Start-LauncherUiStopAndClose}catch{Add-LauncherUiLog ('Stop and close: '+$_.Exception.Message+"`r`n");[Windows.Forms.MessageBox]::Show($_.Exception.Message,'Stop and close instances')|Out-Null}})
    $forceClose.Add_Click({try{Confirm-LauncherUiForceClose}catch{Add-LauncherUiLog ('Force close: '+$_.Exception.Message+"`r`n");[Windows.Forms.MessageBox]::Show($_.Exception.Message,'Force close LDPlayer',[Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Warning)|Out-Null}})
    $Ui.Save.Add_Click({try{Save-LauncherUiSettings;Add-LauncherUiLog "Settings saved.`r`n"}catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'Settings')|Out-Null}})
    $Ui.Reload.Add_Click({try{Read-LauncherUiSettings;Read-LauncherUiAccounts}catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'Reload')|Out-Null}})
    $Ui.Reset.Add_Click({try{Confirm-LauncherUiReset}catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'Reset emulators')|Out-Null}})
    
    
    
    
    $exportData=New-Object LauncherDarkButton;$Ui.ExportData=$exportData;$exportData.Text='Export app data'
    $exportData.Size=[Drawing.Size]::new(142,36);$exportData.Margin=[Windows.Forms.Padding]::new(0,4,8,4);$actions.Controls.Add($exportData)
    $exportData.Add_Click({try{Start-LauncherUiAppDataExport}catch{Add-LauncherUiLog ($_.Exception.Message+"`r`n");[Windows.Forms.MessageBox]::Show($Ui.Form,$_.Exception.Message,'App-data export',[Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Warning)|Out-Null}})
    $importData=New-Object LauncherDarkButton;$Ui.ImportData=$importData;$importData.Text='Import app data'
    $importData.Size=[Drawing.Size]::new(142,36);$importData.Margin=[Windows.Forms.Padding]::new(0,4,8,4);$actions.Controls.Add($importData)
    $importData.Add_Click({try{Start-LauncherUiAppDataImport}catch{Add-LauncherUiLog ($_.Exception.Message+"`r`n");Show-LauncherAppDataNotice $_.Exception.Message 'App-data import' -Failure}})
    Arrange-LauncherCompactToolbar
    $actions.Add_SizeChanged({if($Ui.Form.IsHandleCreated -and -not $Ui.Form.IsDisposed){$null=$Ui.Form.BeginInvoke([Action]{Update-LauncherUiToolbarHeight})}})
    $form.Add_Shown({Update-LauncherUiInputSizes;Update-LauncherUiToolbarHeight});$form.Add_Resize({Update-LauncherUiInputSizes;Update-LauncherUiToolbarHeight})
    $form.Add_FormClosing({
        param($sender,$event)
        if($Ui.RenewTask){$event.Cancel=$true;[IO.File]::WriteAllText($Ui.RenewTask.StopPath,'stop');return}
        if($Ui.ImportTask){$event.Cancel=$true;[IO.File]::WriteAllText($Ui.ImportTask.StopPath,'stop');return}
        if($Ui.ExportTask){$event.Cancel=$true;[IO.File]::WriteAllText($Ui.ExportTask.StopPath,'stop');Add-LauncherUiLog 'Cancelling app-data export. Close the launcher after it finishes.';return}
        if($Ui.ForceClosePending -or $Ui.ForceCloseTask){$event.Cancel=$true;[Windows.Forms.MessageBox]::Show('Wait for the current instance-close operation to finish before closing the launcher.','Closing LDPlayer')|Out-Null;return}
        $busy=($Ui.Process -and -not $Ui.Process.HasExited) -or (Test-LauncherRunning $Ui.Directory)
        if($busy){
            $event.Cancel=$true
            if(-not $Ui.CloseWhenStopped -and [Windows.Forms.MessageBox]::Show($(if($Ui.Operation -eq 'Reset'){'Stop the reset after the current disk operation finishes, then close? An incomplete reset must be run again before Start tool.'}else{'Stop the tool before closing? Your emulators and apps will stay open.'}),'Close launcher',[Windows.Forms.MessageBoxButtons]::YesNo,[Windows.Forms.MessageBoxIcon]::Question) -eq [Windows.Forms.DialogResult]::Yes){$Ui.CloseWhenStopped=$true;Stop-LauncherUiRun}
        }
    })
    $timer=New-Object Windows.Forms.Timer;$Ui.Timer=$timer;$timer.Interval=1000
    $timer.Add_Tick({try{Update-LauncherUi}catch{Add-LauncherUiLog ('UI refresh: '+$_.Exception.Message+"`r`n")}})
    try {
        Set-LauncherUiDarkTheme $form
        Read-LauncherUiSettings;Read-LauncherUiAccounts;Update-LauncherUi;$timer.Start()
        $null=$form.ShowDialog()
    }finally{
        Close-LauncherUiAccountForm
        if($Ui.ResetCount){$Ui.ResetCount.Dispose()};if($Ui.BatchInventoryTask){$Ui.BatchInventoryTask.Worker.Stop();$Ui.BatchInventoryTask.Worker.Dispose();$Ui.BatchInventoryTask=$null};$timer.Stop();$timer.Dispose();if($Ui.CloseEmulatorsTip){$Ui.CloseEmulatorsTip.Dispose()};if($Ui.ArrangeTip){$Ui.ArrangeTip.Dispose()};if($Ui.EndpointTip){$Ui.EndpointTip.Dispose()};$form.Dispose()
        if($Ui.ArrangeTask){$Ui.ArrangeTask.Worker.Stop();$Ui.ArrangeTask.Worker.Dispose()}
        if($Ui.ForceCloseTask){$Ui.ForceCloseTask.Worker.Stop();$Ui.ForceCloseTask.Worker.Dispose()}
        if($Ui.LogArchiveWriter){$Ui.LogArchiveWriter.Dispose();[IO.File]::Delete($Ui.LogArchivePath)}
        if($Ui.OutputSink){$Ui.OutputSink.Dispose()};if($Ui.Process -and $Ui.Process.HasExited){$Ui.Process.Dispose()}
    }
}


if ($env:LAUNCHER_FLOW_MODE -notin @('worker','console','reset')) {
    try {Show-LauncherUi -LauncherPath $env:LAUNCHER_FLOW_FILE;exit 0}
    catch {
        $failure=$_
        $log=Write-LauncherUiStartupError $failure
        if($env:LAUNCHER_FLOW_HOST_DIAGNOSTICS -ne '1'){
            Add-Type -AssemblyName System.Windows.Forms
            $notice='UI could not open: '+$failure.Exception.Message
            if($log){$notice+="`r`n`r`nDetails saved to:`r`n"+$log}
            [Windows.Forms.MessageBox]::Show($notice,'launcher')|Out-Null
        }
        exit 1
    }
}
try {[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)}catch{}
$runDirectory = $null
$runMutex=$null; $runHeld=$false; $runPaths=$null
try {
    $configPath = if($env:LAUNCHER_FLOW_MODE -eq 'worker' -and $env:LAUNCHER_CONFIG_PATH){[IO.Path]::GetFullPath($env:LAUNCHER_CONFIG_PATH)}else{(Get-LauncherConfigPath ([IO.Path]::GetDirectoryName($env:LAUNCHER_FLOW_FILE)))}
    $runPaths=Get-LauncherRunPaths ((Get-LauncherConfigRoot $configPath))
    $runMutex=New-Object Threading.Mutex $false,$runPaths.MutexName
    try {$runHeld=$runMutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$runHeld=$true}
    if(-not $runHeld){throw 'The tool is already running from this folder.'}
    $runId=[guid]::NewGuid().ToString('N')
    $runDirectory=Join-Path ([IO.Path]::GetTempPath()) "launcher-$runId"
    if($env:LAUNCHER_FLOW_RUN_DIRECTORY){
        $candidate=[IO.Path]::GetFullPath($env:LAUNCHER_FLOW_RUN_DIRECTORY)
        if(-not $candidate.StartsWith([IO.Path]::GetFullPath([IO.Path]::GetTempPath()),[StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetFileName($candidate) -notmatch '^launcher-[0-9a-f]{32}$'){throw 'Invalid tool state directory.'}
        $runDirectory=$candidate
    }
    if(-not (Test-Path -LiteralPath $runDirectory)){$null=New-Item -ItemType Directory -Path $runDirectory}
    [IO.File]::WriteAllText($runPaths.RecordPath,(@{ProcessId=$PID;RunDirectory=$runDirectory}|ConvertTo-Json -Compress))
    if($env:LAUNCHER_FLOW_MODE -eq 'reset'){
        $Config=Get-LauncherResetSettings $configPath
        $Config.StopFilePath=Join-Path $runDirectory 'stop.request'
        Invoke-LauncherGeneralReset
        exit 0
    }
    Assert-LauncherResetNotPending ((Get-LauncherConfigRoot $configPath))
    $Config = Read-FlowConfig -Path $configPath
    Apply-LauncherWorkerLaunchChoices $Config
    $startupGroup=0;if($env:LAUNCHER_SERVER_LINK_GROUP){$null=[int]::TryParse($env:LAUNCHER_SERVER_LINK_GROUP,[ref]$startupGroup)}
    Assert-LauncherStartupConnections $Config $startupGroup
    $Config.StopFilePath=Join-Path $runDirectory 'stop.request'
    if(-not $Config.LauncherVpnOnly){$Config.RestoreBackupPath=Resolve-LauncherRecoverySource -Settings $Config -Directory ((Get-LauncherConfigRoot $configPath)) -CheckClosed}
    $launcher = [IO.File]::ReadAllText($env:LAUNCHER_FLOW_FILE)
    $marker = ':LAUNCHER_' + 'POWERSHELL'
    $source = $launcher.Substring($launcher.LastIndexOf($marker) + $marker.Length)
    $tokens = $null
    $parseErrors = $null
    $ast = [Management.Automation.Language.Parser]::ParseInput($source, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count) { throw ($parseErrors.Message -join '; ') }
    $functions = $ast.FindAll({param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst]}, $true)
    $definitions = $functions.Extent.Text -join "`n"
    Initialize-LauncherServerGroup $Config
    if($Config.LauncherServerGroup){[IO.File]::WriteAllText((Join-Path $runDirectory 'server-group.json'),(@{Number=$Config.LauncherServerGroup;Ids=@($Config.LauncherGroupIds);Origins=@($Config.LauncherGroupOrigins)}|ConvertTo-Json -Compress),[Text.UTF8Encoding]::new($false))}
    Start-LauncherDisplayKeepAlive
    Initialize-GameAppDataStore
    if(@(Get-ActiveRestoreInstanceIds).Count -gt 0){Write-Host 'Waiting for an existing instance restoration to finish before starting repairs or emulators...'}
    while(@(Get-ActiveRestoreInstanceIds).Count -gt 0 -and -not (Test-FlowStopRequested)){Start-Sleep -Seconds 1}
    if (-not (Test-FlowStopRequested)) {Invoke-StartupRepairPolicy}
    if (Test-FlowStopRequested) {Write-Host 'Tool stopped. Emulators and apps were left open.';exit 0}
    $results = @(Invoke-SelectedEmulators -Settings $Config -FunctionDefinitions $definitions -StateFile (Join-Path $runDirectory 'last-launch.txt') -MutexName "Local\Launcher-$runId")
    if (Test-FlowStopRequested) {Write-Host 'Tool stopped. Emulators and apps were left open.';exit 0}
    if ($results.Count -eq 0) { throw 'No emulator workers were started. Check ExcludedLdPlayerIds in config.ini. The launcher window will stay open so you can read this message.' }
    $failed = @($results | Where-Object { -not $_.Succeeded })
    foreach ($result in $results) {
        if ($result.Succeeded) {
            if ($result.Action -eq 'AlreadyInGame') { Write-Host "LDPlayer $($result.InstanceId): already in a game; server link skipped." }
            elseif ($result.Action -eq 'AlreadyJoining') { Write-Host "LDPlayer $($result.InstanceId): already joining a game; duplicate link skipped." }
            elseif ($result.Action -eq 'LinkOpened') { Write-Host "LDPlayer $($result.InstanceId): server link opened." }
            elseif ($result.Action -eq 'MonitorStopped') { Write-Host "LDPlayer $($result.InstanceId): game watcher stopped." }
            else { Write-Host "LDPlayer $($result.InstanceId): completed." }
        }
        else { Write-Host "LDPlayer $($result.InstanceId): $($result.Error)" -ForegroundColor Red }
    }
    Write-Host "Finished. Successful: $($results.Count - $failed.Count). Failed: $($failed.Count)."
    if ($failed.Count -gt 0) { exit 1 }
    exit 0
}
catch {
    Write-Host ('Stopped: ' + $_.Exception.Message) -ForegroundColor Red
    exit 1
}
finally {
    Stop-LauncherDisplayKeepAlive
    try {Clear-LauncherRunState -Directory $runDirectory}
    catch {Write-Host ('Temporary state cleanup was skipped: '+$_.Exception.Message)}
    finally {
        if($runHeld -and $runPaths){
            try{$record=ConvertFrom-Json ([IO.File]::ReadAllText($runPaths.RecordPath));if($record.ProcessId -eq $PID){Remove-Item -LiteralPath $runPaths.RecordPath -Force -Confirm:$false -ErrorAction SilentlyContinue}}catch{}
        }
        if($runHeld){$runMutex.ReleaseMutex()};if($runMutex){$runMutex.Dispose()}
    }
}
