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
:LAUNCHER_POWERSHELLfunction Stop-LauncherUiRandomText {
    if($Ui.RandomTextTask){[IO.File]::WriteAllText($Ui.RandomTextTask.StopPath,'stop');Set-LauncherUiProperty $Ui.RandomText Text 'Cancelling typing...'}
}
function New-LauncherRandomText {
    $alphabet='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789'
    do{$value=-join (1..15|ForEach-Object{$alphabet[(Get-Random -Minimum 0 -Maximum $alphabet.Length)]})}while($value -cnotmatch '[A-Za-z]' -or $value -notmatch '[0-9]')
    return $value
}
function Complete-LauncherUiRandomText {
    $task=$Ui.RandomTextTask
    if(-not $task -or -not $task.Handle.IsCompleted){return}
    try{
        $output=@($task.Worker.EndInvoke($task.Handle))
        if($task.Worker.Streams.Error.Count){throw $task.Worker.Streams.Error[0].Exception}
        $result=$output[-1]
        $message=if($result.Cancelled){'Random typing cancelled. Typed in '+@($result.Sent).Count+' emulator(s).'}elseif(-not $result.Total){'No running, non-excluded emulators.'}else{'Random text typed in '+@($result.Sent).Count+' of '+$result.Total+' running, non-excluded emulator(s).'}
        if(@($result.Failed).Count){$message+=' Could not confirm typing in IDs: '+($result.Failed -join ', ')+'.'}
        Add-LauncherUiLog ($message+"`r`n")
    }catch{Add-LauncherUiLog ('Random text: '+$_.Exception.GetBaseException().Message+"`r`n")}
    finally{$task.Worker.Dispose();if([IO.File]::Exists($task.StopPath)){[IO.File]::Delete($task.StopPath)};$Ui.RandomTextTask=$null;Set-LauncherUiProperty $Ui.RandomText Text 'Type random text'}
}
function Start-LauncherUiRandomText {
    if($Ui.RandomTextTask){Stop-LauncherUiRandomText;return}
    $resetActive=$Ui.Operation -eq 'Reset' -and (($Ui.Process -and -not $Ui.Process.HasExited) -or (Test-LauncherRunning $Ui.Directory))
    if($Ui.ForceClosePending -or $Ui.ForceCloseTask -or $Ui.ExportTask -or $Ui.ImportTask -or $Ui.SdTask -or $resetActive){throw 'Wait for the current emulator operation to finish.'}
    $settings=Get-LauncherRuntimeSettings $Ui.ConfigPath
    $values=Read-LauncherUiConfig $Ui.ConfigPath;$settings.ExcludedLdPlayerIds=$values.ExcludedLdPlayerIds
    if($Ui.Settings){$null=$Ui.Settings.EndEdit();foreach($row in $Ui.Settings.Rows){if($row.Tag -eq 'ExcludedLdPlayerIds'){$settings.ExcludedLdPlayerIds=[string]$row.Cells[1].Value}}}
    $directory=Join-Path $Ui.Directory 'restore';$null=[IO.Directory]::CreateDirectory($directory)
    $stop=Join-Path $directory ('type-random-'+[guid]::NewGuid().ToString('N')+'.stop');$settings.StopFilePath=$stop
    $definitions=foreach($name in (Get-LauncherRandomTextFunctionNames)){'function '+$name+" {`n"+(Get-Command $name -CommandType Function).Definition+"`n}"}
    $worker=[Management.Automation.PowerShell]::Create()
    try{
        $null=$worker.AddScript('param($Definitions,$Settings) $ErrorActionPreference="Stop";. ([scriptblock]::Create($Definitions));Invoke-LauncherTypeRandomText $Settings').AddArgument(($definitions -join "`n")).AddArgument($settings)
        $handle=$worker.BeginInvoke();$Ui.RandomTextTask=@{Worker=$worker;Handle=$handle;StopPath=$stop}
        Set-LauncherUiProperty $Ui.RandomText Text 'Cancel typing'
        Add-LauncherUiLog "Typing random text in parallel into running, non-excluded emulators...`r`n"
    }catch{$worker.Dispose();throw}
}
function Initialize-LauncherRandomTextControl {
    if($Ui.RandomText){return}
    $button=New-Object LauncherDarkButton;$button.Text='Type random text';$button.Size=[Drawing.Size]::new(148,30);$button.AccessibleName='Type random text into running non-excluded emulators';$Ui.RandomText=$button
    $button.Add_Click({try{Start-LauncherUiRandomText}catch{Add-LauncherUiLog ('Random text: '+$_.Exception.GetBaseException().Message+"`r`n")}})
    $tip=[Windows.Forms.ToolTip]::new();$tip.SetToolTip($button,'Type a different 15-character mix of letters and numbers in parallel into every running, non-excluded emulator. Uses the current input field. Does not press Enter.');$Ui.RandomTextTip=$tip
}
function Invoke-LauncherRandomTextOne {
    param($Settings,[int]$Id,[string]$Value,$Gate)
    $Config=$Settings;$InstanceIndex=$Id
    try{
        while(-not $Gate.Wait(50)){if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Random typing cancelled.')}}
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Random typing cancelled.')}
        $result=Invoke-NoRootNative @('adb','--index',"$Id",'--command',('shell input text '+$Value+' && echo LAUNCHER_RANDOM_TEXT_TYPED')) ([int]$Config.CommandTimeout)
        return @{Id=$Id;Sent=($result.Output -match '(?m)^LAUNCHER_RANDOM_TEXT_TYPED\s*$');Cancelled=$false}
    }catch [OperationCanceledException]{return @{Id=$Id;Sent=$false;Cancelled=$true}}
    catch{return @{Id=$Id;Sent=$false;Cancelled=$false}}
}
function Invoke-LauncherTypeRandomText {
    param($Settings)
    $Config=$Settings;$InstanceIndex=-1
    $excluded=[Collections.Generic.HashSet[int]]::new()
    foreach($entry in @($Settings.ExcludedLdPlayerIds)){
        foreach($value in ([string]$entry -split ',')){
            if(-not $value.Trim()){continue};$excludedId=0
            if(-not [int]::TryParse($value.Trim(),[ref]$excludedId) -or $excludedId -lt 0){throw 'Check ExcludedLdPlayerIds before typing random text.'}
            $null=$excluded.Add($excludedId)
        }
    }
    $sent=[Collections.Generic.List[int]]::new();$failed=[Collections.Generic.List[int]]::new();$used=[Collections.Generic.HashSet[string]]::new();$cancelled=$false
    $listing=Invoke-NoRootNative @('list2') ([int]$Config.CommandTimeout)
    if(-not $listing.Success){throw 'Could not read the running emulator list.'}
    $ids=[Collections.Generic.HashSet[int]]::new();$validRows=0
    foreach($line in ([string]$listing.Output -split '\r?\n')){
        $fields=$line.Split(',');$id=0;$uiPid=0;$vmPid=0
        if($fields.Count -lt 7 -or -not [int]::TryParse($fields[0],[ref]$id) -or $id -lt 0 -or -not [int]::TryParse($fields[5],[ref]$uiPid) -or -not [int]::TryParse($fields[6],[ref]$vmPid)){continue}
        $validRows++
        if(-not $excluded.Contains($id) -and ($uiPid -gt 0 -or $vmPid -gt 0 -or $fields[4] -eq '1')){$null=$ids.Add($id)}
    }
    if(-not $validRows){throw 'LDPlayer returned no usable emulator records.'}
    if(-not $ids.Count){return @{Sent=@();Failed=@();Cancelled=$false;Total=0}}
    if(Test-FlowStopRequested){return @{Sent=@();Failed=@();Cancelled=$true;Total=$ids.Count}}
    $state=[Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    foreach($name in (Get-LauncherRandomTextFunctionNames)){$state.Commands.Add([Management.Automation.Runspaces.SessionStateFunctionEntry]::new($name,(Get-Command $name -CommandType Function).Definition))}
    $pool=[Management.Automation.Runspaces.RunspaceFactory]::CreateRunspacePool(1,$ids.Count,$state,$Host)
    $gate=[Threading.ManualResetEventSlim]::new($false);$tasks=[Collections.Generic.List[object]]::new()
    try{
        $pool.Open()
        foreach($id in @($ids|Sort-Object)){
            if(Test-FlowStopRequested){$cancelled=$true;break}
            do{$value=New-LauncherRandomText}while(-not $used.Add($value))
            $worker=[Management.Automation.PowerShell]::Create();$worker.RunspacePool=$pool
            try{
                $null=$worker.AddScript('param($Settings,$Id,$Value,$Gate) $ErrorActionPreference="Stop";Invoke-LauncherRandomTextOne $Settings $Id $Value $Gate').AddArgument($Settings).AddArgument($id).AddArgument($value).AddArgument($gate)
                $handle=$worker.BeginInvoke();$tasks.Add(@{Worker=$worker;Handle=$handle;Id=$id;Done=$false})
            }catch{$worker.Dispose();$failed.Add($id)}
        }
        $gate.Set()
        while(@($tasks|Where-Object{-not $_.Done}).Count){
            if(Test-FlowStopRequested){$cancelled=$true}
            foreach($task in $tasks){
                if($task.Done -or -not $task.Handle.IsCompleted){continue}
                try{
                    $output=@($task.Worker.EndInvoke($task.Handle));$result=$output[-1]
                    if($result.Cancelled){$cancelled=$true}elseif($result.Sent){$sent.Add($task.Id)}else{$failed.Add($task.Id)}
                }catch{$failed.Add($task.Id)}
                finally{$task.Done=$true;$task.Worker.Dispose()}
            }
            if(@($tasks|Where-Object{-not $_.Done}).Count){Start-Sleep -Milliseconds 50}
        }
    }finally{
        $gate.Set()
        foreach($task in $tasks){if(-not $task.Done){try{$task.Worker.Stop()}finally{$task.Worker.Dispose()}}}
        $pool.Close();$pool.Dispose();$gate.Dispose()
    }
    return @{Sent=@($sent|Sort-Object);Failed=@($failed|Sort-Object);Cancelled=$cancelled;Total=$ids.Count}
}
function Close-LauncherUiRandomText {
    $task=$Ui.RandomTextTask
    if($task){Stop-LauncherUiRandomText;try{$task.Worker.Stop()}finally{$task.Worker.Dispose();if([IO.File]::Exists($task.StopPath)){[IO.File]::Delete($task.StopPath)};$Ui.RandomTextTask=$null}}
    if($Ui.RandomTextTip){$Ui.RandomTextTip.Dispose()}
}
function Get-LauncherRandomTextFunctionNames {return @('ConvertTo-NativeArgument','Enter-LauncherAdbInterval','Get-LauncherRandomTextFunctionNames','Get-UniversalAdbInterval','Initialize-LauncherAdbInterval','Invoke-LauncherRandomTextOne','Invoke-LauncherTypeRandomText','Invoke-NoRootNative','New-LauncherRandomText','Test-FlowStopRequested')}
function Request-HybridMonitorSetup {
    param([string]$Reason)
    $script:PoolSetupReason=$Reason
    Write-FlowStatus ('Setup needed: '+$Reason) -Key SetupReason -Emulator
    Assert-PoolSetupTurn
}
function Complete-HybridHealthySetup {
    param($Record)
    if($Config.LauncherVpnOnly -or (Test-EmulatorPoolReplacementQueued $Record) -or $script:PendingInstanceReplacement -or $script:PendingEmulatorRestore -or $script:AppCrashRestartPending -or $script:AppAttemptReplacementPending -or $script:BothAppsVpnRecovery -or $script:HybridForceJoinAfterRecovery){return $false}
    if($script:PoolPendingRecovery -and $script:PoolPendingRecovery.EmulatorOnly){return $false}
    $base=$Config
    try{
        $instance=Get-NoRootInstance
        if(-not $instance -or $instance.ProcessId -le 0 -or -not $instance.AndroidStarted -or $script:NoRootReadyBoot -ne $instance.ProcessId -or $script:HybridBoot -ne $instance.ProcessId -or -not $script:HybridApps){return $false}
        if((Get-NoRootRootMode) -or (Test-PoolScheduledRestartDue $instance)){return $false}
        if(Read-PendingDataReplacement){return $false}
        foreach($package in $base.GamePackages){
            $app=$script:HybridApps[$package]
            if(-not $app -or ($app.NeedsFreshJoin -and -not $app.LinkSentUtc)){return $false}
        }
        $script:CurrentEmulatorInstance=$instance;$script:AppWindowSnapshotTicks=0
        foreach($package in $base.GamePackages){
            $Config=$base.Clone();$Config.GamePackage=$package;$Config.LauncherPackage=$package;$script:PoolActivePackage=$package
            $app=$script:HybridApps[$package]
            if((Get-LauncherSessionState -RequireReady:([bool]$app.LinkSentUtc)) -cne 'InGame'){return $false}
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
function Get-LauncherCloseTaskFunctionNames {param([switch]$Graceful) if($Graceful){return @('Assert-InstanceReplacementDirectory','Assert-PoolSetupTurn','Clear-ProcessCheckCache','Close-AppsBeforeManualShutdown','Confirm-AdbTransportFailure','ConvertTo-LauncherConfigKey','ConvertTo-NativeArgument','Enter-EmulatorLoadingSlot','Enter-LauncherAdbInterval','Flush-ReplacementFile','Format-LauncherLogReason','Get-AdbTransportFailure','Get-AppAttemptFailureKey','Get-BootInventory','Get-InstanceInfo','Get-LauncherCloseProcessSnapshot','Get-LauncherConfigPath','Get-LauncherConfigRoot','Get-LauncherDefaultConfigValues','Get-LauncherRunPaths','Get-LauncherRuntimeSettings','Get-LauncherShutdownWorkerFunctionNames','Get-LauncherSupportedConfigValues','Get-LauncherUiRuntimeSettings','Get-LoadingLimitPolicy','Get-NoRootConfigPath','Get-NoRootRootMode','Get-UniversalAdbInterval','Initialize-LauncherAdbInterval','Invoke-Android','Invoke-LauncherBatchCloseRunningInstances','Invoke-LauncherCloseInstance','Invoke-LauncherCloseRunningInstances','Invoke-LauncherForceCloseProcesses','Invoke-Ld','Invoke-NoRootNative','New-LdCommandTimeoutError','Prepare-GameAppDataForOpening','Read-LauncherUiConfig','Register-AppAttemptFailure','Register-FlowStageTimeout','Register-GameAttemptFailure','Request-EmulatorLoadingSlot','Request-NoRootReplacement','Reset-AppCrashTracking','Set-BootRequestPhase','Set-EmulatorLiveObservation','Set-EmulatorRestoreRequired','Start-LauncherProcess','Sync-AppCrashBoot','Test-EmulatorResponsive','Test-FlowStopRequested','Test-LoadingActionPermission','Test-StatusCheckCommand','Update-LauncherConfigFormat','Wait-FlowPause','Wait-LoadingActionPermission','Wait-StatusCheckSlot','Write-FlowStatus','Write-ReplacementTextFile')};return @('Get-LauncherRunPaths','Invoke-LauncherForceCloseProcesses')}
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
        LdPlayerOpenTimeout = '120'; LauncherOpenTimeout = '60'; GameJoinTimeout = '120'; GameHomeTimeout = '60'; AppStateRecoveryTimeout = '10'; GameReadyLogMarker = ''
        UniversalAdbInterval = '2'; CommandTimeout = '30'; PollInterval = '1'; MinCheckDelay = '1'; RetryDelay = '2'
        InstanceLaunchDelay = '5'; InstanceRelaunchDelay = '10'
        MaxLoadingInstances = '5'; InstancesPerRow = '10'; LoadingInstanceThreshold = '10'; MaxLoadingInstancesAboveThreshold = '3'
        MaxLoadingApps = '2'
        AutoRestartHours = '0'; PostSyncDelay = '20'
        
         SkipRepairNextStart = '0'
        InstanceOpenTimeoutLimit = '2'; GameOpenTimeoutLimit = '2'; AppCrashLimit = '2'; AppAttemptFailureLimit = '2'
        PackageCheckFailuresBeforeRestart = '2'; PackageCheckRecoveryCyclesBeforeRestore = '2'; PackageCheckRetryDelay = '10'
        MaxReplacingInstances = '1'; RestoreBackupFile = ''; RecoveryMode = 'Backup'; RecoveryTemplateId = '0'; ResetInstanceCount = '20'
        MaxInstanceLaunchAttempts = '3'; LauncherRelaunchDelay = '3'; MaxServerLinkAttempts = '0'
        MonitorGame = '1'; GameCheckInterval = '5'; RobloxEndpointProxy = ''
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
function Initialize-LauncherArrangeControl {
    if(-not $Ui.Arrange -or $Ui.ArrangeBox){return}
    $box=[Windows.Forms.Panel]::new();$box.Size=[Drawing.Size]::new(196,32);$box.BorderStyle='FixedSingle';$box.AccessibleName='Arrange windows and instances per row'
    $number=[Windows.Forms.NumericUpDown]::new();$number.Minimum=1;$number.Maximum=50;$number.Value=10;$number.Dock='Right';$number.Width=58;$number.AccessibleName='Instances per row';$number.Margin=[Windows.Forms.Padding]::new(0)
    $Ui.Arrange.Dock='Fill';$Ui.Arrange.Margin=[Windows.Forms.Padding]::new(0)
    $box.Controls.Add($Ui.Arrange);$box.Controls.Add($number);$Ui.ArrangeBox=$box;$Ui.InstancesPerRow=$number
    $tip=[Windows.Forms.ToolTip]::new();$tip.AutoPopDelay=15000;$tip.SetToolTip($number,'Instances per row. Used by Arrange windows; Save settings remembers this value.');$Ui.ArrangeTip=$tip
    if($Ui.ArrangeStatus){$Ui.ArrangeStatus.Add_MouseEnter({if($Ui.ArrangeTip){$Ui.ArrangeTip.SetToolTip($Ui.ArrangeStatus,[string]$Ui.ArrangeStatus.Text)}})}
}
function Get-LauncherWindowListing {
    param($Settings)
    return (Get-LauncherBatchNativeListing $Settings)
}
function New-LauncherResetDialog {
    param([int]$Count=20)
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
    param([int]$Count=20)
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
    $country=([string]$env:LAUNCHER_PIA_SERVER_GROUP).ToUpperInvariant()
    if($country){
        if($country -notmatch '^[A-Z]{2}$'){throw 'The worker received an invalid PIA group. Select a cached group and start again.'}
        $Settings.PiaServerGroup=$country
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
function Assert-LauncherVpnOnlyDataRecoverySafe {
    $journal=Read-PendingDataReplacement
    if(-not $journal){return}
    if($journal.Phase -cne 'Closing' -or $journal.SourceHash -or $journal.InstalledHash -or $journal.Sd){
        throw 'A disk replacement was interrupted after file changes began. Finish recovery in Games + VPN before using VPN only. Files were kept.'
    }
    $root=Join-Path $Config.LdPlayerInstallPath "vms\leidian$InstanceIndex"
    foreach($name in @('data.vmdk','sdcard.vmdk')){if(-not [IO.File]::Exists((Join-Path $root $name))){throw 'An emulator disk is missing. Finish recovery in Games + VPN before using VPN only.'}}
    Write-FlowStatus 'Saved data recovery deferred in VPN-only mode. Existing disks will be used.' -Key VpnOnlyDataDeferred -Emulator
}
function Test-LauncherUiVpnOnly {
    return ($Ui.LaunchMode -and $Ui.LaunchMode.SelectedIndex -eq 1)
}
function Save-LauncherLaunchChoices {
    if($Ui.RestoringLaunchChoices -or -not $Ui.ConfigPath -or (Test-LauncherRunning $Ui.Directory)){return}
    $values=@{}
    if($Ui.ServerGroup){$values.SelectedEmulatorGroup=[string][math]::Max(0,$Ui.ServerGroup.SelectedIndex)}
    if($Ui.LaunchMode){$values.LaunchMode=if(Test-LauncherUiVpnOnly){'VpnOnly'}else{'GamesAndVpn'}}
    if($Ui.PiaGroup -and $Ui.PiaGroup.SelectedItem -and $Ui.PiaGroup.SelectedItem.Country){$values.PiaServerGroup=[string]$Ui.PiaGroup.SelectedItem.Country}
    try{Set-LauncherConfigValues $Ui.ConfigPath $values}catch{Add-LauncherUiLog ('Launch choices could not be saved: '+$_.Exception.Message+"`r`n")}
}
function Get-LauncherPiaReader {return @{Base64='H4sIAAAAAAAEAI1aDXRbR5W+856kJ+vH+rNjW45txU5iJY1/4tix/JM4/kui2nEc23HjtDSVpWf7JbIkS7LjhBbSTYnbXZZSoCH8l6WhQBcoNC1lKWzZpj/AdrenC0vOdmFJYSls90AWtud09xS638x7UuQkew7W+XTv3Lkzc+fOnTvznhVTl23N20LE2sdem4785pG7Qh8IZ1cm3tp9f/mnjrX//U9eDBKliGh5stVLxt9b9UQvkS7fBDwsE7WC7jURKaBPWYgOgl4BlUDPFYGvJroEGqskmgGOAvPAh4HngTeA3wC/B9haoo3AEJAC7gJWgPuBJ4HvAC8ArwI/BV4Dfg38J3AFeBP4H+Bt4B1AroJdgAPwAGXAeqAB2AocBc4AnwEuAD8A/g3wweYwMAfcA3wSeBx4EXgNeBOw1hDVAH3ABDAHnAE+DjwBfA/4CfBHwB8gagb6gGngJHAa+CDwJeCbwEvAz4H/Av4A+NYR1QFNQCvQBQwAe4AhYD8wDhwCbgemgaPAPLAALAEngbuB9wH3AZ8Cvg68APwj8GPgNeBXwBXgLeCPgLWWyAX4gQNAFrgLOAN8BHgSuAj8APgn4FXgdeAK8AfAXIf2QBmwCWgC2oBuoB8YBg4Bx4BF4B7gA8B54NvAy8C/AP8BvAn8EShdT7QBaAV2ACOACiwAJ4H3AfcBDwCfBr4IPAE8D7wMXAJeB34HvAWwDUQWoBjwAQGgCWgDuoB+YC9wALgD0IA0cBq4DzgLPApcAJ4Gvgf8A/DPwE+BtwBlI5EXqAU2Ac1ADxAGDgN3AEngBPBe4AxwP3AO+Azgwx5aA/gBLAvBtQTTCV0TqgnbkYLGXtwM3ARsARqARqAJaAa2Ai2k79U2YDvQDoSADqAT6AK6gR3ATqAH2AX0AgeAKeB24AhwBxABpoESIzfE/LqtzCiXGXwc8nKDz4KvMPg7wWPLk9nQ57zd4NcaPG9bZfD3FPC8bcDg3w8e4UEenm+MPr0FffoMvsrgHzJ0ygx5jcF/weif848ZOhUFbTn/lDFWhTFWtcE/Y7T1G/1XGW1e9Ov9c72XC/hLRv81BXYGCvh1BbZx/mfGfDn/K7++HrWGzpjBc1+NG/x/g58w+LcLeFOlnp8576i8Kuc25+QlBTprwU8a/Hrwtxj8uQL95oJ+QpV6nNQZth02eG7brQa/CzrvMvi94G8zeL6mOX6iQP6Q4Wce97dBboLH+/lcULsgKKOsUX6I9PpniMcVo1PCn276a1AZ3iwWVKKjgpbSktCvIadBiwVtoqigzXRMUBu9V9Cb6K8ELafzglrpq4Ka6OtG/VOC+uiioEH6AagFn/sFNdMHBa2kBwWtpe8QPzf1cRVE7XOgVqNsxe7+GmgRbaNFUBt2xReIx3wd3SOoQu8TlNEZQR10r0HfL6iF/tIof0hQL31E0C30cYN+wqCfNOinBC2iRwVtoK8I2mjQGnqCxw3G+wtBLfQBQXW5G/QxQTcI6kGL7xHfi156nvjeK6Y/E7SM7hO0gv5cUC89AFqKdnzePIdogsr0sEE/T3xf6n4pw2qtEN93m0W5Apnt3YJupTuN8l2CMvqMUf6coF56QdASYZff6M+PEWKC6nZWYqe9h8c+dtvfEt/HHnpE0E30NPFYdNPHBNXLNfDbWUFd9EXi+9RPnya+V6tJFbSGTghaRSeN8t2CrqdvC7qRvmvU/52ISz2X5fLTcG4v1evUdE39PuBF1MWBr9Tr68PvXj9D0uXxfZns7h/RO3SZ2a0/8rxDP/rWO+STDpJPDuJeUU2nS05byq2XT5Z8Zc/l3/W8dKZJMlk6JS+dfjLHO2gh0I41tUkPSExqbTGRt9Jl90kr5DMtU2ugHv0dRl91tB0Xk9Olp5XyoodTO2w//tzPel460SSZizqlUiov2ib+3uh56cEmSTF3SnbRrxv9fu3rotebXPbWXVV02nR6Tbn14x/jf2/mLfIUWMRbbsfusNm/9lhrM1p2uexeu8tegpnzuf8Wc3+v2ENekpgP9tnIL4/CxkWceRlaJ13whiQzKT2baJ7HqMlr9lq8yjrr4+XeDq+/7Z4R8u6tu3cDee1tlT76kMPEHnt6wEGOBTeDh22OAafV8diXh/B9yW5nwd/gTHvU69j+iUpCjf30T5Se095y94z4+2XPlyXJvRBoQyTapSbJKXVKMrGneUvl98FfKj0hh4W2xU302CNBiT0Sctio9aNWCpnN1PKcTB4Xe+6SycTY89D+qtKz7bwZsymloNMb2Gbm/CEKKtse5NwIBSXl9x5Z6fG4+DnLxFnrqNDjJuXmJ34xcomMDyM35BfEHu1QMA4l3FXIKg624Hai1sH8UoISgW7U28BfFHwQ6+WVvSUhyQf9Gq4vcX0JNOHepdPADuwOmxRs90tP5luFpPXXt0DdJlFXgrrAqjq/2YG2XTjheD3yfF/QxVqCzmv1uM6HoOM3nxNjHSKbOWSuJL/ZJspTosytXcvbmXk7M6jfIqO+B7uU18vwHFsfYi4KmZzQXQ9dGwsxhRbcG3g7xYNHnIS7UsjbfH609eMW5YCOhxaaFbq7iHsgCM+FJCt5JKeil+qVS7LMgj/30GeN84rRo8wqqEI3YQ34eZNwu/goGI3famxsB5PFPk+4PWL0kLKX0u59gi+V6FTaPcQtkUNyN+TDXC7XyPCYezPW1mHqMFnA3wQ++AbvE+eYeYe5ArJNkNks7Rt92Atm4jZSTkpMUnaxA0GrUxG0iNeacv28wGfEuXrFCV90sCL0oBg9eOEfjzgP+H2PifOan42bRU5j4j7qQblHyC00JOQmGhFnHCOZld+Cpd7DLeWWhOGXAQSvX0ki/vzss2ItK0QknqMQs6OmSPg9qDgUJbUJp4SfzeS1dA3rKo0HRe0J3ofsIb/pInlLvZYQ8wqtvfBeB3LGVa+4LEfNDPF5Aj3PFfRcTX6b0cbmsHXYTEKXt7HlRsB6wWOyX3bn+oYFwQm/cjyv4Wc2CilbdAuZA+MGMC6/R9kUvh+D5Txi4VGFRyxfd7/VLCJ2RfS/2tLgxsKSX0kVWLKpYIwqur5XU0GvGNe+4LYIKwp6VFb3/s2C3vdCvhMz5/yuPO8reojaP4retvsVe24VrvNvLWaRcpfCDr/VRYnmNbRi81nd6H0jbm/8e5RKrfBLcz2dUrhfVrenwpJZt+1vCmxbixh4Uoy+bLvR6sp0o7mSqHUWyOoVfi5bEKdOcfYz3Mr0vczjuRF0QdwdmLhT1YF+X9wZGP3W2A/ljGde7AOm98Po25JZnNUyPVGh3+mRh00y7hE845iwhxkLmfpwelmpbR1/JhP5GDkadTJfPexzmc+1BdmvQ7KQvlvhR/c6vt+RNb0ionTegbuW7ll+p72qW837k/Qynk0YY8r64EWnoVGPfGjOa/P7nT6P9cJeJp4d9Zy2W1Dup5cxn0F9PjKfD490vmv5OtQxh8iqem709rtkP7PfqGYbrym6UU2dS+ZekP+fkyqEVjx/yyI7yuR1c7tzZ+G/VvC7NH/uNYvntaA57W4Secsjng24/Zcr9DzmxUpuROy14HbmYF5vInAzOA/LPeO+XqE/v/rpWdxZTeI+mRvnjWvOXJNYa8RDhf58TVhlB0bzysE2pzzNnweYH9p90PFLQ5hNvxh1WjLleb/E8nzC3aGvv3ubEQf9uAE74DOL0PGJugGjrgFPM17fgnsQ5WJhnyzstBD3nwnf/wu73sXzLX0U63UcNqRJw9h+aR6WNouT1ivXtcIfga3Uh+j0liYCe/HsV7e9HrI9uEU7TH5LCnezIpomh6WuHfLmMO1W/JYP30DqsNRYLNifF0hT+BnjhjUOZWzZTD+1Wsemlnmu84o7rFdhIe9U2zl+T0E+dduEZoei0JqiGHrejZv3JasV97CQ8mta96K/aD8yNNEO6wO02wqf2B8X0fEU2awd1hU8eemexmytA8Jbp7DeXDPHc8/xGOCruu6Z9lEn1doqEOG4PQTK4EsHpZo7yVa0m+/EXWZaesiGiBrjGrLfrGegUcRZCM8RUfi6AzlgGrc8PyFbYjUcIpYV4RUvORx1zbpXhnELcTqKabcD/VBS9MPvmyEH+nEw6nDk+tnzJ/VT6yiF7iClAq3QrXfobXcbbYM7/Y5vkebAKjsSNM1XwxoWdWeQz/hbG4dl2mqhdPMYnSlacDeKe1O6eZzO4nuCn7jm05TeNUKff26huZiW5HTzKKRp936sUNp9AN98xIR7C0bTx775T7Lb6dDr6x36DPryM3A6jDZUt1Vvs4uhDWr0d2AtiOeI2IcmmhPPTyZxx+Xx/g1x11CwW/nzpokuGfJXhdxOr4vnKRO1Ml3ezrjcJe4h/LnqgCj7MKuXJXpWYiXfZazk34Hvgn9Vwukii32+C4mFvwsIWb4B7W7arjxOd2AHYTw2C+pj7vp2twk3i0dEDvKzLxH3pxm7ug696/ddReL3rxoe61fvxPJF4W9zHb8Fr675Rr6m6pqaL+drru197TWambzmOqG54O41auL5mvXX1Hw/X1N7Tc2yUVMrKdhvPkgTgQpkVL88i/UvEVq6hlfiN2u0lttaKsTNeiN2Ugi3p0smhfHYajPxiMB9wuI061y9+ZIkseAveMyZWTHy2sP5vPYokxkVn2e1LnaTi1W5YBaSMPO5qs93sxJXNUQr0smHI9IS8/F8WEwVPPEXD11mlS622fXsO8zjemd5iHkcPXQC9UND3TVDrMQ91CKd7KoeWjl8b7i7e+2tDWepnWd5Km5Et2jz7JBUvUWanoKKJvm3SDNVQ688O3R2RSo5I8WnqiVflXR0KrAyJLkx8NChaik5Vb1yRZOcW6TMVPX5w933S8enqjdIy1MbpIWqDSvaVundU9UN+yarayprcIXjlizXMLcnVM287o7qoW7pRNXobYcpyatWljV8qIRPaA2fsXjtwj8XcGgVV7MOVzfdz9kV7QLzuC8PDWnd1azU1QjTWZnr8orkYqXF3VLq8WqpWHALj1ffu1w91LB89vzK2YvdFyqlY1PSmjN0u/AX87qW0fyVV8TXK+hleejtHrTirz/z74KZAangfLQbMgvp7zzsuFvn3g3XGbTCaFOGWwgv1xtyryHfYPS10Sjzd0qSaLfRoBWi74qCviWDmg2qGDJXvq3HoF7Rdp14w6brrBdvlfR37no/VnHGWwzrGenvZfT2olUAN5YgrQ/2aJsaN08kZ2fjaiCaTCTUaFZLJgLTi9lsMnFbZnNn42baCq0M1II9nbff2bkJ0uCAljG0AzPp5HxgcnTkzv5IIqrGN902jSZ11zXpN9SzSa4slBie7Tbv7CJHZ28q1RdJd05HoseorrM/b8d4NK2qic7JVGI4GY1wyagWPaamb6R01fojuvVQQsMxdZbrqPFVyhk1ko7OYUyyd6aFxkhkXiVrdzSuJbTsTrJ063RDb/9EeP/Ikd6xPQf3DY5MHBkfnDgyMXho4kj/3t6x8cEDBwdH+gfJ0t8Lgqfd/v0jI4P9E7hAzkUSs1piNpCzvIfYAEkDA2Tew00gFiYpHCY5HObMMLGbiQ2TNIzS8DDJw2DwhWNimH/bh0e1SH8ynkxnukjhhYNaFzQPU/twJBFLJ7VYUyQaVTMZbVqLa9kTGTW9pEXVpt5C4bguDCdmkl3kv9owlWo6qPUuZpPzwtQuKsvXzaYjqTktmmkagwO7yJevSGaa+hYTsbjaRaV54WJWizf1RTLq9tYu8q4WH5qPd1FLXrakqcdXm7za1pFkzDC09U9uc4uWiCWP662qhmOR+JJ2rCmSSCSzYl5N49psIpJdTKt89tdXT8ylk8fh3zXDRyNLkSYt2bR/MZtazI5n02pkns8zJx9Na4m82KeL41jwpr5kMq5G4MHyAiFiIT2uLiyq2CBd5CmsiUcymRuIunNjCdHgclRN6QuzrkAcjsfV2Uh8HNarBSruApV9kewcX4irkv3TR8VCri2QjS0mstp8YR+FLTBNxHEXVVwn61vU4jE1fY36iUxWnV8tg2PVSKyLagpkaXWG78kmbORMNr0YzSbTfFWuV9inZueSaFyi14lYCmfVdES0cBdIh7UMZlY9nEzPNi3Px1OL8XjT0lYeeAh8LRLXTnJj14wkA0saQgYpbzTcGzgugqaRlNHe/qHePYNk59KIngipnBeQW7LpZDywmMBYWjyCpo3kRM0RIz3sHyIvLxrb/0hv3ziSBZVw2fD+/l6htC88Ph4e2UMOLj0YPtI3uCc8QjajNDgyoOuDPzjSO9kbHu7tGx7sDFBxfus38rmiBd/9Oi+PqTEyH5zY3RAi5WDiWCJ5HKllkqRJ5JHJmwHkkkmeRiZ5RpEmD5NlSo3Hk8eJHSbpMJLMYSQf6fAwmQ+LTCPd2geEyXvr9XHqu/UGkbRKmAsWi+4/0FRKTcSoKJJFDRKzSiaR5i3TSWSPDFmi4tggU1TV4mSN8oG0mRNkRiaGWpEg3OHUFk3ONxqZoHFRi+jpKplujCbTamNh/hqfwwxvSfOh07SON0ultSXsEmxaNZ1Qs3oKyXVGCtZ3RkvPC4YfIuQwmN3cSMqfjEjnvXqbwKosJPSzaiLbEFMzUdiOZlmyxNQokhinWd6pLZY/NUlRE3xSMbLDOwPJ6OK8ylugMBGZJSto5hYtOwfJwmIkniG3TsOzCUy2HwmWTOqyliXTDKKXzDPxyGyGk8XMHCkzybQ4zmxg1Nm0mINnVs32CZeHjUOQrBD1z2ELkzPH9QvDRQVfCCrlnD61AcwsrYn8QGsgHlCxVmk1VrB/xSA5ub5tRV/DkRNYiGJwo1j6yKwqrCsS5TSftwJ2LJnMivE4E070wt1Lqp7QRdOCs0vYO67Np+J6T7z5hLqcJReYwkAQ/U3i0AjHxtRMcjEd1RvYINa7zpAyF8mM8MZFcxqSCq4FJ0hCUFi0xFLymEp2LdOfj8EiLTNoLJxNy4zCRceT6Ri5tMyknlEmkgdx8pJVMxIUWeJqYhYL6Ywb9wA9pIpyxQyZ5iNaghRYHJ1TMyTPR5bJMq97T55HlT2BCcDJfKOQE4Wr2YxMCW66KSHiLDmd5V3JyUW4NKW7mpzYBIiD+V59QyopLSJcraT4GRZPkAsnXOEJRaZ0JHGM7DxlN+C4xDKQjxd4+F9NmPBcWo2eiMIrFv0KxZvoTm6A/+T0Ira/ftHilOdyKs8Ypuf6gphHfoacGTWbO8u5o1HUD18qzqxefHMmrqopkKyYHkg6m99BVlHke8glOD4Ot527Kstd5cwmx+eS6ayeqMiKos6ZQObJvBSJLyKiBNk/A0ZfVzIfT2NN6ZPsPe8ZCL27lucwbNLaztqYuly7pRZJJoWDgbu4YR6LISqmF2dRhfhqwMpGj2UW5zO1nTPYxuqWWixsQySl1Xa2bN9Sm5mLNGxFk8h0JDLdur1juk2djrXGYi3T0x1bpyPNamz7TGtbS3v7TCSitkYj6HVJTWcwGBqFGrc3tiDxLNXeRZKTvcjWWsqksm1lSllHmaVsJ56XIGLlJeJ55u5Tpl+UsaJLPlb0w1Izf5voZzb9I997yvT0RgaNSxuZ7VwVs91Tx2xvQ/sKyh8BTlUy2w/XM9u9QWa7sgF8IytLGM8VO/EQdKBef3Y5YPxPmEh/10jGc80z9fw9BdGFev09Ji8XG9RT8EyWo7nf9PH+c7/r488+ud/2mejq7/t4/7nf+Fno6u/8WIDE+2H+Wz/Z4Pn/oJlb//0G/32QFNDH4r8FNAWuzocMnv+P2xzQbeL/y8bjv5DzeVgMOf9fN38JzXn+e8T/A+304MrIKAAA';Sha256='35A86AE6BB6B67C90550C47836A546A62D716DAACF424294406D919574F80E2E'}}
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
function Invoke-LauncherPiaConnection {
    Open-LauncherPia
    $deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout)
    $screen=Wait-LauncherPiaColor {
        param($screen)
        return (Test-LauncherPiaReady $screen)
    } $deadline 'waiting for the PIA top-bar color'
    Initialize-LauncherPiaReader
    while($true){
        $location=Get-LauncherPiaCandidate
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
            $script:PiaRejected[[string]$location.Id]=$true
            Write-FlowStatus ('PIA search did not show '+$location.Name+'. Choosing another location.') -Key PiaMissing -Emulator
            $deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.CommandTimeout)
            Invoke-LauncherPiaAction back -Deadline $deadline
            $null=Wait-LauncherPiaColor {param($screen)Test-LauncherPiaReady $screen} $deadline 'returning to the location selector'
            continue
        }
        Wait-LauncherPiaProtected $location.Name
        return $location.Name
    }
}
function New-LauncherPiaGroupControl {
    param($Panel)
    $combo=[Windows.Forms.ComboBox]::new();$combo.DropDownStyle='DropDownList';$combo.Size=[Drawing.Size]::new(210,30)
    $combo.Margin=[Windows.Forms.Padding]::new(0,4,6,4);$combo.DisplayMember='Label';$combo.AccessibleName='PIA server group'
    $null=$combo.Items.Add([pscustomobject]@{Country='';Label='PIA groups - refresh first'});$combo.SelectedIndex=0;$combo.Enabled=$false
    $box=[Windows.Forms.Panel]::new();$box.BorderStyle='FixedSingle';$box.Size=[Drawing.Size]::new(258,32);$box.Margin=[Windows.Forms.Padding]::new(0,4,6,4);$box.AccessibleName='PIA server group and refresh'
    $Panel.Controls.Add($box);$Ui.PiaGroupBox=$box
    $refresh=if('LauncherDarkButton' -as [type]){New-Object LauncherDarkButton}else{[Windows.Forms.Button]::new()}
    $refresh.Text='Refresh';$refresh.Size=[Drawing.Size]::new(70,30);$refresh.Margin=[Windows.Forms.Padding]::new(0,4,6,4);$refresh.AccessibleName='Refresh PIA groups'
    $refresh.Dock='Right';$refresh.Width=68;$refresh.Margin=[Windows.Forms.Padding]::new(0)
    $combo.Dock='Fill';$combo.Margin=[Windows.Forms.Padding]::new(0);$combo.FlatStyle='Flat'
    $box.Controls.Add($combo);$box.Controls.Add($refresh);$Ui.PiaRefresh=$refresh
    $refresh.Add_Click({
        if($Ui.LoadingPiaGroups -or (Test-LauncherRunning $Ui.Directory)){return}
        try{Update-LauncherPiaGroupChoices -Load;Add-LauncherUiLog "PIA server groups refreshed.`r`n"}
        catch{
            $message=$_.Exception.Message
            Update-LauncherPiaGroupChoices
            Add-LauncherUiLog ($message+"`r`n")
            if($Ui.Form){[Windows.Forms.MessageBox]::Show($Ui.Form,$message,'PIA server groups',[Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Warning)|Out-Null}
        }
    })
    $combo.Add_SelectionChangeCommitted({Save-LauncherPiaGroupSelection})
    return $combo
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
    $complete=$readerCommand -and ($result.Output -match '(?s)PIA_UI_BEGIN\s*<\?xml.*</hierarchy>\s*PIA_UI_END' -or $result.Output -match '(?m)^PIA_ACTION_OK\s*$' -or ($Command -match 'PiaUi confirm(?:\s|$)' -and $result.Output -match '(?m)^PIA_CONNECT_ABSENT\s*$'))
    if($readerCommand -and $result.Output -match '(?m)^PIA_UI_UNAVAILABLE: ([^\r\n]{1,160})'){throw [TimeoutException]::new(('PIA element reader failed while '+$Matches[1]+'.'))}
    if(-not $result.Success -and -not $complete -and -not $AllowUnacknowledged){
        throw [TimeoutException]::new('PIA control or Android response was unavailable.')
    }
    return [string]$result.Output
}
function Test-LauncherPiaUiReady {
    if(-not $Ui.PiaGroup -or $Ui.LoadingPiaGroups){return $false}
    if($Ui.PiaUiStamp -cne (Get-LauncherPiaUiStamp)){
        if($Ui.PiaGroup.DroppedDown){return $false}
        Update-LauncherPiaGroupChoices
    }
    if($Ui.PiaGroupsUnavailable -or -not $Ui.PiaGroup.SelectedItem){return $false}
    $country=[string]$Ui.PiaGroup.SelectedItem.Country
    return (@($Ui.PiaCachedGroups|Where-Object{$_.Country -ceq $country -and @($_.Locations|Where-Object{-not $_.Offline}).Count -gt 0}).Count -eq 1)
}
function Wait-LauncherPiaUi {
    param([scriptblock]$Condition,[datetime]$Deadline,[string]$Stage)
    while((Get-LauncherVpnTime) -lt $Deadline){
        Assert-PoolSetupTurn
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while waiting for PIA.')}
        try{$screen=Get-LauncherPiaUi $Deadline;if(& $Condition $screen){return $screen}}
        catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch [OperationCanceledException]{throw}
        catch [TimeoutException]{}
        $remaining=[int][math]::Ceiling(($Deadline-(Get-LauncherVpnTime)).TotalSeconds)
        if($remaining -gt 0){Wait-FlowPause ([math]::Min([int]$Config.VpnPollInterval,$remaining))}
    }
    throw [TimeoutException]::new("PIA timed out: $Stage.")
}
function Test-LauncherPiaNodeId {
    param($Node,[string]$Id)
    return $Node.GetAttribute('resource-id').EndsWith($Id,[StringComparison]::Ordinal)
}
function Test-LauncherPiaInternet {
    $reply=Invoke-LauncherPiaNative 'shell ping -c 3 -W 5 google.com; echo LAUNCHER_PING_DONE'
    if($reply -notmatch '(?m)^LAUNCHER_PING_DONE\s*$'){throw [TimeoutException]::new('Android did not finish the VPN ping check.')}
    return ($reply -match '(?m)^\s*3 packets transmitted,\s*3 (?:packets )?received,')
}
function Get-LauncherPiaCachePath {
    param($Settings=$Config)
    return (Join-Path (Get-LauncherConfigRoot $Settings.ConfigFilePath) 'pia-server-groups.json')
}
function Get-LauncherPiaUiStamp {
    $stamp=[Collections.Generic.List[string]]::new()
    foreach($path in @((Join-Path $Ui.Directory 'pia-server-groups.json'))){
        if([IO.File]::Exists($path)){$file=Get-Item -LiteralPath $path;$stamp.Add($file.Length.ToString()+':'+$file.LastWriteTimeUtc.Ticks.ToString())}else{$stamp.Add('missing')}
    }
    return ($stamp -join '|')
}
function Invoke-LauncherPiaRecovery {
    param([switch]$GameCheck,[switch]$ScreenshotCheck)
    Assert-PoolSetupTurn
    $instance=Get-NoRootInstance
    if($instance -and $script:PiaRecoveryBoot -gt 0 -and $instance.ProcessId -gt 0 -and $instance.ProcessId -ne $script:PiaRecoveryBoot){$script:PiaRecoveryPending=$false;return}
    $probe=Invoke-NoRootNative @('adb','--index',"$InstanceIndex",'--command','shell echo LAUNCHER_PIA_ANDROID_READY') 3
    if($probe.Success -and $probe.Output -ceq 'LAUNCHER_PIA_ANDROID_READY'){
        if($GameCheck){Write-FlowStatus 'Game-app check unavailable; Android responds. Retrying without reopening PIA.' -Key PiaGameCheck -Emulator;return}
        if($ScreenshotCheck){Write-FlowStatus 'PIA process check is unavailable; Android responds. Retrying without counting a VPN failure or replacing disks.' -Key PiaCapture -Emulator;return}
        Write-FlowStatus 'Android is responding. Restarting PIA and choosing another location.' -Key PiaRecovery -Emulator
        $script:PiaRecoveryPending=$false;$script:PiaCaptureRetryBoot=0
    }else{
        Write-FlowStatus 'Android is not responding. Restarting this emulator before retrying PIA.' -Key PiaRecovery -Emulator
        Close-NoRootManagedInstance
        Invoke-SpacedEmulatorLaunch -Relaunch
        $script:PiaRecoveryPending=$false;$script:PiaReaderBoot=0;$script:VpnVerifiedBoot=0;$script:NoRootReadyBoot=0;$script:NoRootAdbCheckedBoot=0;$script:RequiredAppsCheckedKey=$null
        $signal=[OperationCanceledException]::new('PIA recovery restarted the emulator. Normal setup will continue on its next turn.');$signal.Data['PoolNeedsSetup']=$true;throw $signal
    }
}
function Open-LauncherPia {
    Assert-PoolSetupTurn
    if(Get-NoRootRootMode){throw 'PIA cannot be opened while Android root is enabled.'}
    if($script:PiaCaptureRetryBoot -eq $script:AppDataBootIdentity -and $script:AppDataBootIdentity -gt 0){$script:PiaCaptureRetryBoot=0;return}
    $script:PiaOpeningState=$null
    $script:PiaPendingProtected=$null
    $closed=Invoke-NoRootNative @('adb','--index',"$InstanceIndex",'--command','shell am force-stop com.privateinternetaccess.android') ([int]$Config.CommandTimeout)
    if(-not $closed.Success){throw [TimeoutException]::new('PIA did not close. It will not be opened until closing succeeds.')}
    $result=Invoke-NoRootNative @('runapp','--index',"$InstanceIndex",'--packagename','com.privateinternetaccess.android') ([int]$Config.CommandTimeout)
    if(-not $result.Success){Wait-LauncherPiaOpen}
}
function Get-LauncherRequiredApps {
    if(Test-LauncherRunningGameApp){
        Set-LauncherPiaAssumedReady
        if($Config.LauncherVpnOnly){return @()}
        return @($Config.GamePackages)
    }
    if($Config.LauncherVpnOnly){return @('com.privateinternetaccess.android')}
    return @($Config.GamePackages)+@('com.privateinternetaccess.android')
}
function Read-LauncherPiaGroups {
    param($Settings=$Config)
    $path=Get-LauncherPiaCachePath $Settings
    if(-not [IO.File]::Exists($path)){return $null}
    try{
        if((Get-Item -LiteralPath $path).Length -gt 4194304){throw 'Oversized cache.'}
        $cache=ConvertFrom-Json ([IO.File]::ReadAllText($path));$seen=@{}
        $source=[IO.Path]::GetFullPath((Join-Path $Settings.LdPlayerInstallPath 'vms\leidian0\data.vmdk'))
        if($cache.Version -ne 1 -or $cache.SourcePath -ine $source -or -not @($cache.Groups).Count){throw 'Wrong cache source or version.'}
        foreach($group in @($cache.Groups)){
            if($group.Country -notmatch '^[A-Z]{2}$' -or $seen.ContainsKey([string]$group.Country) -or -not $group.Name -or @($group.Locations).Count -lt 5){throw 'Invalid country group.'}
            $seen[[string]$group.Country]=$true;$ids=@{}
            foreach($location in @($group.Locations)){
                if($location.Country -cne $group.Country -or $location.Id -notmatch '^[A-Za-z0-9_.-]{1,120}$' -or $ids.ContainsKey([string]$location.Id) -or -not $location.Name -or $location.Name.Length -gt 160 -or $location.Name -match '[\x00-\x1f]'){throw 'Invalid location.'}
                $ids[[string]$location.Id]=$true
            }
        }
        return $cache
    }catch{return $null}
}
function Initialize-LauncherPiaColorsNative {if('LauncherPiaColorPixels' -as [type]){return};$gate=[string]::Intern('Launcher.PiaColors');[Threading.Monitor]::Enter($gate);try{if(-not ('LauncherPiaColorPixels' -as [type])){Add-Type -ReferencedAssemblies @('System.dll','System.Drawing.dll') -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LauncherPiaColorPixels {
 [StructLayout(LayoutKind.Sequential)]struct Point{public int X,Y;}
 [DllImport("user32.dll")]static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll")]static extern bool IsIconic(IntPtr h);
 [DllImport("user32.dll")]static extern bool IsWindow(IntPtr h);
 [DllImport("user32.dll")]static extern bool GetClientRect(IntPtr h,out WindowRect r);
 [DllImport("user32.dll",SetLastError=true)]static extern bool PrintWindow(IntPtr h,IntPtr dc,uint flags);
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
 public sealed class Result{public string Color="Unknown",Detail="";public bool Visible;public int Width,Height,PowerX=-1,PowerY=-1;}
 static bool OwnsWindow(IntPtr handle,int pid){uint owner;return pid>0&&IsWindow(handle)&&GetWindowThreadProcessId(handle,out owner)!=0&&owner==(uint)pid;}
 static bool OwnsRenderer(IntPtr main,IntPtr renderer,int pid){return OwnsWindow(main,pid)&&IsWindow(renderer)&&(GetAncestor(renderer,2)==main||GetAncestor(renderer,3)==main);}
 static System.Drawing.Bitmap PrintClient(IntPtr window){
  WindowRect r;if(!GetClientRect(window,out r))throw new System.IO.IOException("Window client dimensions are unavailable.");
  int width=r.Right-r.Left,height=r.Bottom-r.Top;
  if(width<32||height<32||(long)width*height>16777216)throw new System.IO.IOException("Window client dimensions are invalid ("+width+"x"+height+").");
  var bitmap=new System.Drawing.Bitmap(width,height,System.Drawing.Imaging.PixelFormat.Format32bppArgb);
  try{
   using(var graphics=System.Drawing.Graphics.FromImage(bitmap)){
    graphics.Clear(System.Drawing.Color.Magenta);var dc=graphics.GetHdc();bool printed;int error;
    try{printed=PrintWindow(window,dc,3);error=Marshal.GetLastWin32Error();}finally{graphics.ReleaseHdc(dc);}
    if(!printed)throw new System.IO.IOException("PrintWindow failed (Windows error "+error+")."+(error==5?" Run launcher and LDPlayer with matching administrator permissions.":""));
   }
   return bitmap;
  }catch{bitmap.Dispose();throw;}
 }
 static Result InspectWindowBitmap(System.Drawing.Bitmap bitmap,int left,int top,int width,int height,int androidWidth,int androidHeight,string detail){
  if(width<32||height<32||left<0||top<0||left+width>bitmap.Width||top+height>bitmap.Height)throw new System.IO.IOException("Renderer bounds are outside the captured window client.");
  double scale=Math.Min(width/(double)androidWidth,height/(double)androidHeight);
  int contentWidth=(int)Math.Round(androidWidth*scale),contentHeight=(int)Math.Round(androidHeight*scale);
  left+=(width-contentWidth)/2;top+=(height-contentHeight)/2;int columns=21,rows=32;int[] samples=new int[columns*rows];
  for(int y=0;y<rows;y++)for(int x=0;x<columns;x++){
   int px=left+(int)((contentWidth-1)*(0.10+x*0.80/(columns-1))),py=top+Math.Min(contentHeight-1,y*Math.Max(8,contentHeight/5)/(rows-1));
   samples[y*columns+x]=bitmap.GetPixel(px,py).ToArgb()&0xffffff;
  }
  bool blank=true;foreach(int pixel in samples)if(pixel!=0&&pixel!=0xff00ff){blank=false;break;}
  if(blank)throw new System.IO.IOException("Window capture returned blank or unpainted top-bar pixels.");
  return new Result{Visible=true,Color=Detect(samples,columns),Width=androidWidth,Height=androidHeight,Detail=detail};
 }
 static Result CaptureWindow(long mainHandle,long renderHandle,int pid,int androidWidth,int androidHeight){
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
   int width=r.Right-r.Left,height=r.Bottom-r.Top;
   if(width<32||height<32||(long)width*height>16777216||androidWidth<32||androidHeight<32)throw new System.IO.IOException("PIA renderer dimensions are invalid.");
   string detail=minimized?"Emulator window capture; minimized state preserved":"Emulator window capture",rendererFailure="";Result result=null;
   try{using(var bitmap=PrintClient(renderer)){result=InspectWindowBitmap(bitmap,0,0,width,height,androidWidth,androidHeight,detail);}}catch(System.IO.IOException failure){rendererFailure=failure.Message;}
   if(result==null||result.Color=="Unknown"){
    if(!OwnsRenderer(main,renderer,pid))throw new System.IO.IOException("PIA emulator changed during capture.");
    var origin=new Point();MapWindowPoints(renderer,main,ref origin,1);
    try{using(var bitmap=PrintClient(main)){var fallback=InspectWindowBitmap(bitmap,origin.X,origin.Y,width,height,androidWidth,androidHeight,detail+"; main-window renderer crop");if(fallback.Color!="Unknown"||result==null)result=fallback;}}
    catch(System.IO.IOException failure){if(result==null)throw new System.IO.IOException("Renderer capture: "+rendererFailure+" Main-window capture: "+failure.Message);}
   }
   if(!OwnsRenderer(main,renderer,pid))throw new System.IO.IOException("PIA emulator changed during capture.");
   return result;
  }finally{if(minimized&&OwnsWindow(main,pid))ShowWindowAsync(main,7);}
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
   int columns=21,rows=32;int[] samples=new int[columns*rows];
   for(int y=0;y<rows;y++)for(int x=0;x<columns;x++){
    int px=(int)((bitmap.Width-1)*(0.10+x*0.80/(columns-1))),py=Math.Min(bitmap.Height-1,y*Math.Max(8,bitmap.Height/5)/(rows-1));
    samples[y*columns+x]=bitmap.GetPixel(px,py).ToArgb()&0xffffff;
   }
   return new Result{Visible=true,Color=Detect(samples,columns),Width=bitmap.Width,Height=bitmap.Height,Detail="ADB screenshot top-bar colors"};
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
function Set-LauncherPiaAssumedReady {
    $script:PiaAssumedBoot=$script:AppDataBootIdentity;$script:VpnVerifiedBoot=$script:AppDataBootIdentity;$script:PiaVerifiedGroup=$Config.PiaServerGroup
    $script:VpnConnectionFailureCount=0;$script:PiaRecoveryPending=$false;$script:PiaRejected=@{};$script:PiaPendingProtected=$null
    Write-FlowStatus 'A game app is running. PIA setup is treated as already checked.' -Key PiaAssumed -Emulator
}
function Test-LauncherPiaProtected {
    param($Screen,[string]$Location)
    return (Get-LauncherPiaColor $Screen) -ceq 'Green'
}
function Get-LauncherPiaPowerState {
    param($Screen)
    switch(Get-LauncherPiaColor $Screen){'Green'{return 'Active'};'Yellow'{return 'Active'};'Red'{return 'Off'};default{return 'Unknown'}}
}
function Get-LauncherPiaScreenshotColor {
    param([datetime]$Deadline=[datetime]::MaxValue)
    Assert-PoolSetupTurn
    Initialize-LauncherPiaColorsNative
    $captureStage='Android process check'
    try{
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before the PIA window capture.')}
        Wait-LauncherPiaOpen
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
        $color=[LauncherPiaColorPixels]::ReadWindow($entry.Handle,$entry.Renderer,$entry.ProcessId,$entry.ResolutionWidth,$entry.ResolutionHeight,([math]::Min(5000,$seconds*1000)),[string]$Config.StopFilePath)
        if($color.Visible){$script:PiaScreenshotSize=@{Boot=$script:AppDataBootIdentity;Width=$color.Width;Height=$color.Height}}
        return $color
    }catch [OperationCanceledException]{throw}
    catch{
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped during the PIA window capture.')}
        $failure=[TimeoutException]::new(('PIA '+$captureStage+': '+$_.Exception.GetBaseException().Message))
        $failure.Data['PiaScreenshotUnavailable']=$true;$failure.Data['PiaCaptureStage']=$captureStage;throw $failure
    }
}
function Test-LauncherPiaReady {
    param($Screen)
    return (Get-LauncherPiaColor $Screen) -cin @('Green','Yellow','Red')
}
function Reject-LauncherPiaLocation {
    param([string]$Location)
    if(-not $script:PiaRejected){$script:PiaRejected=@{}}
    $locations=@($Config.PiaLocations|Where-Object{-not $_.Offline})
    foreach($entry in $locations){if($entry.Name -ceq $Location){$script:PiaRejected[[string]$entry.Id]=$true}}
    if(-not @($locations|Where-Object{-not $script:PiaRejected.ContainsKey([string]$_.Id)}).Count){
        $script:PiaRejected=@{}
        if($locations.Count -gt 1){foreach($entry in $locations){if($entry.Name -ceq $Location){$script:PiaRejected[[string]$entry.Id]=$true}}}
    }
}
function Wait-LauncherPiaProtected {
    param([string]$Location)
    $deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.PiaProtectedTimeout)
    $connectSent=$false;$confirmationRead=$false;$checkConnect=$true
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
                    $deadline=(Get-LauncherVpnTime).AddSeconds([int]$Config.PiaProtectedTimeout)
                    Write-FlowStatus 'PIA Connect clicked. Waiting for the top bar to turn green.' -Key PiaConnectPrompt -Emulator
                }
            }
            $screen=Get-LauncherPiaVisualUi $deadline
            if($confirmationRead -and (Test-LauncherPiaProtected $screen $Location)){return}
            $checkConnect=-not $connectSent -and (Get-LauncherPiaColor $screen) -cne 'Yellow'
        }catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch [OperationCanceledException]{throw}
        catch [TimeoutException]{if($_.Exception.Data['PiaScreenshotUnavailable']){throw}}
        $remaining=[int][math]::Ceiling(($deadline-(Get-LauncherVpnTime)).TotalSeconds)
        if($remaining -gt 0){Wait-FlowPause ([math]::Min([int]$Config.VpnPollInterval,$remaining))}
    }
    throw [TimeoutException]::new('PIA timed out: the top bar did not turn green.')
}
function Get-LauncherPiaReaderFile {
    param($Reader)
    $directory=Join-Path (Get-LauncherConfigRoot $Config.ConfigFilePath) 'restore\pia-ui'
    $path=Join-Path $directory ($Reader.Sha256.ToLowerInvariant()+'.dex')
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
function Assert-LauncherPiaEmulatorsClosed {
    param($Settings=$Config)
    $inventory=Get-BootInventory $Settings
    if(@($inventory.Values|Where-Object{$_.ProcessId -gt 0 -or $_.AndroidStarted -or $_.UiProcessId -gt 0 -or $_.VmProcessId -gt 0}).Count){throw 'Close every LDPlayer instance before creating the PIA server-group cache.'}
    foreach($process in @(Get-Process -Name dnplayer,ld9boxheadless -ErrorAction SilentlyContinue)){
        try{if(-not $process.HasExited){throw 'An emulator process is still closing. Wait for it to exit, then reload the PIA groups.'}}finally{$process.Dispose()}
    }
}
function Get-LauncherPiaCandidate {
    if($script:PiaReservedNext){$reserved=$script:PiaReservedNext;$script:PiaReservedNext=$null;if($reserved.Boot -eq $script:AppDataBootIdentity -and $reserved.Country -ceq $Config.PiaServerGroup){return $reserved.Location}}
    $available=@($Config.PiaLocations|Where-Object{-not $_.Offline -and -not $script:PiaRejected.ContainsKey([string]$_.Id)})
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
            if($row -and $row.ProcessId -gt 0 -and @($row.ProcessId,$row.UiProcessId,$row.VmProcessId) -contains [long]$claim.Boot){$claim.Boot=[long]$row.ProcessId;$claim}
        })
        $owner=$inventory[[int]$InstanceIndex]
        if(-not $owner -or $owner.ProcessId -le 0 -or ($script:AppDataBootIdentity -gt 0 -and $owner.ProcessId -ne $script:AppDataBootIdentity)){throw [TimeoutException]::new('The emulator closed or restarted before a PIA location could be reserved.')}
        $others=@($claims|Where-Object{$_.Country -ceq $Config.PiaServerGroup -and [int]$_.EmulatorId -ne $InstanceIndex})
        $busy=@($others|ForEach-Object{[string]$_.LocationId})
        $free=@($available|Where-Object{$busy -cnotcontains [string]$_.Id})
        if(-not $free.Count){
            $script:PiaWaitingForLocation=$true
            if($script:BootRequestRecord){Set-BootRequestPhase Failed}
            Write-FlowStatus 'All PIA locations in this group are in use. Waiting for a free location.' -Key PiaLocationWait -Emulator
            $wait=[OperationCanceledException]::new('Waiting for an unused PIA location.');$wait.Data['PoolNeedsSetup']=$true;throw $wait
        }
        $previous=@($claims|Where-Object{[int]$_.EmulatorId -eq $InstanceIndex -and $_.Country -ceq $Config.PiaServerGroup}|ForEach-Object{[string]$_.LocationId})
        $different=@($free|Where-Object{$previous -cnotcontains [string]$_.Id});if($different.Count){$free=$different}
        $location=$free|Get-Random
        $claims=@($claims|Where-Object{[int]$_.EmulatorId -ne $InstanceIndex})
        $claims+=@{EmulatorId=[int]$InstanceIndex;Boot=[long]$owner.ProcessId;Country=[string]$Config.PiaServerGroup;LocationId=[string]$location.Id;LocationName=[string]$location.Name}
        Write-TemplateStageManifest $path @{Version=1;Claims=@($claims)}
        $script:PiaWaitingForLocation=$false
        return $location
    }finally{if($held){$mutex.ReleaseMutex()};$mutex.Dispose()}
}
function Wait-LauncherPiaColor {
    param([scriptblock]$Condition,[datetime]$Deadline,[string]$Stage)
    while((Get-LauncherVpnTime) -lt $Deadline){
        Assert-PoolSetupTurn
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while checking PIA color.')}
        try{$screen=Get-LauncherPiaVisualUi $Deadline;if(& $Condition $screen){return $screen}}catch [TimeoutException]{if($_.Exception.Data['PiaScreenshotUnavailable']){throw}}
        $remaining=[int][math]::Ceiling(($Deadline-(Get-LauncherVpnTime)).TotalSeconds)
        if($remaining -gt 0){Wait-FlowPause ([math]::Min([int]$Config.VpnPollInterval,$remaining))}
    }
    throw [TimeoutException]::new("PIA timed out: $Stage.")
}
function Get-LauncherPiaUi {
    param([datetime]$Deadline=[datetime]::MaxValue)
    $output=Invoke-LauncherPiaNative ('shell CLASSPATH='+$script:PiaReaderPath+':/system/framework/uiautomator.jar app_process /system/bin PiaUi read-native') $Deadline
    $start=$output.IndexOf('<?xml');if($start -lt 0){throw [TimeoutException]::new('PIA location elements are unavailable.')}
    $end=$output.IndexOf('</hierarchy>',$start);if($end -lt 0){throw [TimeoutException]::new('PIA returned incomplete location elements.')}
    try{[xml]$ui=$output.Substring($start,$end+12-$start)}catch{throw [TimeoutException]::new('PIA returned invalid location elements.')}
    return $ui
}
function Get-LauncherPiaPowerButton {
    param($Screen)
    return @(Get-LauncherPiaNodes $Screen|Where-Object{(Test-LauncherPiaNodeId $_ ':ConnectionScreen:connection_button') -or $_.GetAttribute('content-desc') -match '(?i)Toggle connection button\s*:'})|Select-Object -First 1
}
function Test-LauncherPiaText {
    param($Screen,[string]$Text)
    foreach($node in @(Get-LauncherPiaNodes $Screen)){if($node.GetAttribute('text').Trim() -ceq $Text){return $true}}
    return $false
}
function Get-LauncherPiaLocationClaimPath {
    param($Settings=$Config)
    return (Join-Path (Get-LauncherConfigRoot $Settings.ConfigFilePath) 'restore\pia-location-claims.json')
}
function Hide-LauncherPia {
    $null=Invoke-LauncherPiaNative 'shell input keyevent 3'
}
function Save-LauncherPiaGroupSelection {
    if($Ui.LoadingPiaGroups -or -not $Ui.PiaGroup.SelectedItem -or (Test-LauncherRunning $Ui.Directory)){return}
    $country=[string]$Ui.PiaGroup.SelectedItem.Country
    if(-not $country){return}
    try{
        Set-LauncherConfigValues $Ui.ConfigPath @{PiaServerGroup=$country}
        $Ui.PiaSelectedCountry=$country
        $Ui.PiaUiStamp=Get-LauncherPiaUiStamp
    }catch{Add-LauncherUiLog ('PIA group could not be saved: '+$_.Exception.Message+"`r`n")}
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
function Get-LauncherPiaColor {
    param($Screen)
    if($Screen.DocumentElement.GetAttribute('foreground') -cne 'com.privateinternetaccess.android'){return 'Unknown'}
    $color=$Screen.DocumentElement.GetAttribute('vpn-color')
    if($color -cin @('Green','Yellow','Red')){return $color}
    return 'Unknown'
}
function Wait-LauncherPiaOpen {
    Assert-PoolSetupTurn
    while($true){
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while opening PIA.')}
        $now=Get-LauncherVpnTime
        $state=$script:PiaOpeningState
        if($state -and $state.Boot -ne $script:AppDataBootIdentity){$state=$null;$script:PiaOpeningState=$null}
        $expired=$state -and ($now-$state.Since).TotalSeconds -ge 30
        $tryOpen=-not $expired -and (-not $state -or ($now-$state.LastAttempt).TotalSeconds -ge 3)
        $command='shell if pidof com.privateinternetaccess.android >/dev/null; then echo PIA_PROCESS_OPEN; else echo PIA_PROCESS_CLOSED; '+$(if($tryOpen){'am start -n com.privateinternetaccess.android/com.kape.vpn.MainActivity; '})+'fi'
        $budget=[int]$Config.CommandTimeout
        if($state -and -not $expired){$budget=[math]::Min($budget,[math]::Max(1,[math]::Ceiling(30-($now-$state.Since).TotalSeconds)))}else{$budget=[math]::Min($budget,30)}
        $output=Invoke-LauncherPiaNative $command ($now.AddSeconds($budget)) -AllowUnacknowledged
        if($output -match '(?m)^PIA_PROCESS_OPEN\s*$'){$script:PiaOpeningState=$null;return}
        if($output -notmatch '(?m)^PIA_PROCESS_CLOSED\s*$'){throw [IO.IOException]::new('Android did not return PIA process status.')}
        if(-not $state){$state=@{Boot=$script:AppDataBootIdentity;Since=$now;LastAttempt=[datetime]::MinValue};$script:PiaOpeningState=$state}
        if($tryOpen){$state.LastAttempt=$now;Write-FlowStatus 'PIA is not open. Retrying every 3s.' -Key PiaOpening -Emulator}
        if(((Get-LauncherVpnTime)-$state.Since).TotalSeconds -ge 30){
            Write-FlowStatus 'PIA did not open for 30s. Closing and reopening PIA.' -Key PiaOpening -Emulator
            $closed=Invoke-NoRootNative @('adb','--index',"$InstanceIndex",'--command','shell am force-stop com.privateinternetaccess.android') ([int]$Config.CommandTimeout)
            if(-not $closed.Success){throw [IO.IOException]::new('PIA did not close before reopening.')}
            $null=Invoke-NoRootNative @('runapp','--index',"$InstanceIndex",'--packagename','com.privateinternetaccess.android') ([int]$Config.CommandTimeout)
            $script:PiaOpeningState=$null;$script:PiaCaptureRetryBoot=$script:AppDataBootIdentity
            $retry=[OperationCanceledException]::new('PIA reopened after 30s of opening attempts.');$retry.Data['PoolNeedsSetup']=$true;throw $retry
        }
        $remaining=[math]::Max(0,30-((Get-LauncherVpnTime)-$state.Since).TotalSeconds)
        $delay=[math]::Max(0,3-((Get-LauncherVpnTime)-$state.LastAttempt).TotalSeconds)
        if($delay -gt 0 -and $remaining -gt 0){Wait-FlowPause ([math]::Min($delay,$remaining))}
    }
}
function Get-LauncherPiaNodes {
    param($Screen)
    return @($Screen.SelectNodes('//node')|Where-Object{$_.GetAttribute('package') -ceq 'com.privateinternetaccess.android' -and $_.GetAttribute('visible') -cne 'false'})
}
function Update-LauncherPiaGroupChoices {
    param([switch]$Load,[switch]$ReloadSelection)
    if(-not $Ui.PiaGroup){return}
    $Ui.LoadingPiaGroups=$true
    try{
        $settings=Read-FlowConfig $Ui.ConfigPath
        $cache=Read-LauncherPiaGroups $settings
        if($Load){$cache=Initialize-LauncherPiaGroups $settings -Refresh}
        $country=if(-not $ReloadSelection -and $Ui.PiaSelectedCountry){[string]$Ui.PiaSelectedCountry}else{[string]$settings.PiaServerGroup}
        $choices=@([pscustomobject]@{Country='';Label=$(if($cache){'PIA server group...'}else{'PIA groups - refresh first'})})
        if($cache){$choices+=@(foreach($group in @($cache.Groups)){[pscustomobject]@{Country=$group.Country;Label=($group.Name+' ('+@($group.Locations).Count+')')}})}
        $fingerprint=($choices|ForEach-Object{$_.Country+'|'+$_.Label}) -join "`n"
        $Ui.PiaGroupsUnavailable=(-not $cache);$Ui.PiaCachedGroups=if($cache){@($cache.Groups)}else{@()};$Ui.PiaGroup.Enabled=([bool]$cache -and -not (Test-LauncherRunning $Ui.Directory))
        if($fingerprint -ceq $Ui.PiaChoicesFingerprint -and -not $ReloadSelection){return}
        $Ui.PiaGroupsUnavailable=(-not $cache);$Ui.PiaCachedGroups=@();$Ui.PiaGroup.Items.Clear()
        $selected=0
        foreach($choice in $choices){$index=$Ui.PiaGroup.Items.Add($choice);if($choice.Country -and $choice.Country -ieq $country){$selected=$index}}
        if($cache){
            $Ui.PiaCachedGroups=@($cache.Groups)
        }
        $Ui.PiaGroup.SelectedIndex=$selected
        $Ui.PiaSelectedCountry=if($selected -gt 0){[string]$Ui.PiaGroup.SelectedItem.Country}else{''}
        $Ui.PiaChoicesFingerprint=$fingerprint
    }catch{
        $Ui.PiaGroupsUnavailable=$true;$Ui.PiaCachedGroups=@();$Ui.PiaChoicesFingerprint=$null;$Ui.PiaGroup.Items.Clear()
        $null=$Ui.PiaGroup.Items.Add([pscustomobject]@{Country='';Label='PIA groups - refresh first'});$Ui.PiaGroup.SelectedIndex=0;$Ui.PiaGroup.Enabled=$false
        if($Load){throw}
    }finally{$Ui.PiaUiStamp=Get-LauncherPiaUiStamp;$Ui.LoadingPiaGroups=$false}
}
function Wait-LauncherPiaOff {
    param($Screen,[datetime]$Deadline)
    while((Get-LauncherVpnTime) -lt $Deadline){
        Assert-PoolSetupTurn
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while turning PIA off.')}
        $state=Get-LauncherPiaPowerState $Screen
        if($state -eq 'Off'){return}
        if($state -eq 'Active'){
            Write-FlowStatus 'Turning PIA off before choosing a location.' -Key PiaDisconnect -Emulator
            try{Invoke-LauncherPiaAction disconnect -Deadline $Deadline}
            catch [System.Management.Automation.PipelineStoppedException]{throw}
            catch [OperationCanceledException]{throw}
            catch [TimeoutException]{}
        }
        $remaining=[int][math]::Ceiling(($Deadline-(Get-LauncherVpnTime)).TotalSeconds)
        if($remaining -gt 0){Wait-FlowPause ([math]::Min([int]$Config.VpnPollInterval,$remaining))}
        try{$Screen=Get-LauncherPiaVisualUi $Deadline}catch [TimeoutException]{$Screen=[xml]'<hierarchy foreground="" vpn-color="Unknown"></hierarchy>'}
    }
    throw [TimeoutException]::new('PIA timed out: waiting for PIA to turn off.')
}
function Initialize-LauncherPiaGroups {
    param($Settings=$Config,[switch]$RequireSelection,[switch]$CachedOnly,[switch]$Refresh)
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
                $cache=[pscustomobject]@{Version=1;SourcePath=[IO.Path]::GetFullPath($source);SourceLength=$stamp.Length;SourceTicks=$stamp.LastWriteTimeUtc.Ticks;SavedUtc=[datetime]::UtcNow.ToString('o');Groups=$groups}
                $path=Get-LauncherPiaCachePath $Settings
                Write-ReplacementTextFile $path ($cache|ConvertTo-Json -Depth 8) ([IO.Path]::GetDirectoryName($path))
            $cache=Read-LauncherPiaGroups $Settings
        }
    }
    if(-not $cache){throw 'No valid PIA server-group cache. Close every instance, then press Refresh beside the PIA group.'}
    if($RequireSelection){
        $selected=@($cache.Groups|Where-Object{$_.Country -ceq ([string]$Settings.PiaServerGroup).ToUpperInvariant()})
        if($selected.Count -ne 1){throw 'Choose a cached PIA group beside the emulator group before starting.'}
        $locations=@($selected[0].Locations|Where-Object{-not $_.Offline})
        if(-not $locations.Count){throw 'The selected PIA group has no available locations.'}
        $Settings.PiaLocations=$locations;$Settings.PiaServerGroup=[string]$selected[0].Country
    }
    return $cache
}
function Initialize-LauncherPiaReader {
    if($script:PiaReaderBoot -eq $script:AppDataBootIdentity -and $script:PiaReaderPath){return}
    $reader=Get-LauncherPiaReader
    $path='/data/local/tmp/launcher-pia-'+$reader.Sha256.Substring(0,16).ToLowerInvariant()+'.dex'
    $local=Get-LauncherPiaReaderFile $reader
    $null=Invoke-NoRootNative @('adb','--index',"$InstanceIndex",'--command',('push '+(ConvertTo-NativeArgument $local)+' '+$path)) ([int]$Config.CommandTimeout)
    $output=Invoke-LauncherPiaNative ('shell sha256sum '+$path)
    if($output -notmatch ('(?i)\b'+[regex]::Escape($reader.Sha256)+'\b')){throw [TimeoutException]::new('PIA UI reader transfer did not verify.')}
    $script:PiaReaderBoot=$script:AppDataBootIdentity;$script:PiaReaderPath=$path
}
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
function Invoke-LauncherPiaAction {
    param([ValidateSet('locations','back','cancel','confirm','connect','disconnect','search','select')][string]$Action,[string]$Value,[datetime]$Deadline=[datetime]::MaxValue)
    if($Action -in @('connect','disconnect','locations','back')){
        if($Action -in @('connect','disconnect')){
            $color=Get-LauncherPiaScreenshotColor $Deadline
            if(-not $color.Visible){throw [TimeoutException]::new('PIA color capture is unavailable.')}
            if(($Action -eq 'disconnect' -and $color.Color -eq 'Red') -or ($Action -eq 'connect' -and $color.Color -in @('Green','Yellow'))){return}
            if($color.Color -eq 'Unknown'){throw [TimeoutException]::new('PIA top-bar color is not ready.')}
        }
        $width=480;$height=270
        if($script:PiaScreenshotSize -and $script:PiaScreenshotSize.Boot -eq $script:AppDataBootIdentity){$width=[int]$script:PiaScreenshotSize.Width;$height=[int]$script:PiaScreenshotSize.Height}
        elseif($script:CurrentEmulatorInstance -and $script:CurrentEmulatorInstance.ResolutionWidth -gt 0){$width=[int]$script:CurrentEmulatorInstance.ResolutionWidth;$height=[int]$script:CurrentEmulatorInstance.ResolutionHeight}
        $x=[int][math]::Round($width/2.0)
        $y=[int][math]::Round($(if($Action -eq 'locations'){156}else{84})*$height/270.0)
        $input='input tap '+$x+' '+$y
        if($Action -eq 'back'){$input='input keyevent 4'}
        $power=$Action -in @('connect','disconnect')
        $command='shell if pidof com.privateinternetaccess.android >/dev/null; then '+$input+$(if($power){''}else{' && echo PIA_POWER_TAP_OK'})+'; else echo PIA_NOT_OPEN; fi'
        $output=Invoke-LauncherPiaNative $command $Deadline -AllowUnacknowledged:$power
        if($output -match '(?m)^PIA_NOT_OPEN\s*$'){
            Wait-LauncherPiaOpen
            $retry=[OperationCanceledException]::new('PIA reopened before continuing setup.');$retry.Data['PoolNeedsSetup']=$true;$script:PiaCaptureRetryBoot=$script:AppDataBootIdentity;throw $retry
        }
        if(-not $power -and $output -notmatch '(?m)^PIA_POWER_TAP_OK\s*$'){throw [TimeoutException]::new('PIA control did not respond.')}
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
function Arrange-LauncherCompactToolbar {
    Initialize-LauncherArrangeControl
    Initialize-LauncherCloseEmulatorsControl
    Initialize-LauncherRandomTextControl
    $toolbar=$Ui.Toolbar
    if(-not $toolbar){return}

    $toolbar.SuspendLayout();$toolbar.Controls.Clear();$toolbar.FlowDirection='TopDown';$toolbar.WrapContents=$false;$toolbar.Padding=[Windows.Forms.Padding]::new(0)
    $rows=@()
    foreach($name in @('Run','Tools','Recovery')){
        $row=[Windows.Forms.FlowLayoutPanel]::new();$row.Name=$name;$row.AutoSize=$true;$row.WrapContents=$true;$row.Margin=[Windows.Forms.Padding]::new(0)
        $toolbar.Controls.Add($row);$rows+=,$row
    }
    $plan=@(
        @{Row=0;Name='Start';Width=72},@{Row=0;Name='Stop';Width=64},@{Row=0;Name='ServerGroup';Width=135},@{Row=0;Name='PiaGroupBox';Width=258},@{Row=0;Name='LaunchMode';Width=136},
        @{Row=1;Name='Save';Width=110},@{Row=1;Name='Reload';Width=75},@{Row=1;Name='ArrangeBox';Width=196},@{Row=1;Name='RandomText';Width=148},@{Row=1;Name='ExportData';Width=120},@{Row=1;Name='ImportData';Width=120},
        @{Row=2;Name='Reset';Width=134},@{Row=2;Name='ReplaceSd';Width=150},@{Row=2;Name='StopClose';Width=178},@{Row=2;Name='CloseEmulators';Width=126},@{Row=2;Name='ForceClose';Width=158}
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
    $groups=@(foreach($group in @($locations|Group-Object Country|Where-Object{$_.Count -ge 5}|Sort-Object Name)){
        $label=switch($group.Name){'US'{'US'};'GB'{'UK'};'AU'{'Australia'};'CA'{'Canada'};default{try{([Globalization.RegionInfo]::new($group.Name)).EnglishName}catch{$group.Name}}}
        [pscustomobject]@{Country=$group.Name;Name=$label;Locations=@($group.Group|Sort-Object Name)}
    })
    if(-not $groups.Count){throw 'PIA has no cached countries with at least five locations.'}
    return $groups
}
function Test-LauncherPiaConnectPrompt {
    param($Screen)
    $title=$false;$button=$false
    foreach($node in @(Get-LauncherPiaNodes $Screen)){
        $text=$node.GetAttribute('text').Trim()
        if($text -ieq 'Changing Location?'){$title=$true}
        if($text -ieq 'CONNECT' -and $node.GetAttribute('enabled') -cne 'false'){$button=$true}
    }
    return $title -and $button
}
function Test-LauncherPiaId {
    param($Screen,[string]$Id)
    foreach($node in @(Get-LauncherPiaNodes $Screen)){if(Test-LauncherPiaNodeId $node $Id){return $true}}
    return $false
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






function Get-LauncherVpnTime {return [datetime]::UtcNow}
function Assert-LauncherSdBackupsReady {
    param($Settings=$Config)
    $state=$Settings.RestoreStateDirectory
    if(-not $state){
        $hash=[Security.Cryptography.SHA256]::Create()
        try{$digest=[BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes([IO.Path]::GetFullPath($Settings.LdPlayerInstallPath).ToLowerInvariant()))).Replace('-','').Substring(0,24)}finally{$hash.Dispose()}
        $state=Join-Path (Get-LauncherConfigRoot $Settings.ConfigFilePath) ('restore\'+$digest)
    }
    $path=Join-Path $state 'sd-replacement.json'
    if([IO.File]::Exists($path)){
        $journal=ConvertFrom-Json ([IO.File]::ReadAllText($path))
        if($journal.Kind -ceq 'TemplateSdReplacement' -and $journal.Phase -ne 'Completed' -and @($journal.Backups).Count){throw 'SD backup updates are unfinished. Use Replace all SD cards to resume before starting the tool.'}
    }
}
function Assert-LauncherSdClosed {
    param($Settings)
    try{Assert-AllBackupEmulatorsClosed $Settings}catch{throw 'Close all LDPlayer instances and their background processes before replacing SD disks, including LDPlayer 0.'}
}
function Start-LauncherUiSdReplacement {
    if($Ui.RandomTextTask){throw 'Wait for random typing to finish or cancel it first.'}

    if($Ui.SdTask){[IO.File]::WriteAllText($Ui.SdTask.StopPath,'stop');Set-LauncherUiProperty $Ui.ReplaceSd Text 'Cancelling SD copy...';return}
    if(($Ui.Process -and -not $Ui.Process.HasExited) -or (Test-LauncherRunning $Ui.Directory) -or $Ui.ExportTask -or $Ui.ImportTask -or $Ui.ArrangeTask -or $Ui.ForceClosePending -or $Ui.ForceCloseTask){throw 'Stop the tool and wait for other operations before replacing SD disks.'}
    $settings=Read-FlowConfig $Ui.ConfigPath
    Assert-LauncherSdClosed $settings
    $inventory=Get-BootInventory $settings;$count=@($inventory.Keys|Where-Object{[int]$_ -gt 0}).Count
    if(-not $inventory.ContainsKey(0) -or -not $count){throw 'LDPlayer 0 and at least one destination emulator must exist.'}
    $message="Replace SD contents in ALL $count registered emulators except LDPlayer 0, including excluded IDs, AND all existing saved emulator backups?`r`n`r`nSource: installed LDPlayer 0 sdcard.vmdk.`r`nExisting destination SD files, scripts and preferences will be overwritten. Backup SD checksums will be updated. Data disks and VM identities stay unchanged. All emulators must remain closed."
    if([Windows.Forms.MessageBox]::Show($Ui.Form,$message,'Replace all SD cards',[Windows.Forms.MessageBoxButtons]::YesNo,[Windows.Forms.MessageBoxIcon]::Warning) -ne [Windows.Forms.DialogResult]::Yes){return}
    $text=[IO.File]::ReadAllText($Ui.LauncherPath);$marker=':LAUNCHER_'+'POWERSHELL';$t=$null;$e=$null
    $ast=[Management.Automation.Language.Parser]::ParseInput($text.Substring($text.LastIndexOf($marker)+$marker.Length),[ref]$t,[ref]$e);if($e.Count){throw 'Could not prepare the SD replacement worker.'}
    $definitions=$ast.FindAll({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst]},$true).Extent.Text -join "`n"
    $worker=[Management.Automation.PowerShell]::Create();$stop=Join-Path ([IO.Path]::GetTempPath()) ('launcher-sd-'+[guid]::NewGuid().ToString('N')+'.stop')
    try{
        $null=$worker.AddScript('param($Definitions,$Settings,$StopPath) $ErrorActionPreference="Stop"; . ([scriptblock]::Create($Definitions)); Invoke-LauncherSdReplacement $Settings $StopPath').AddArgument($definitions).AddArgument($settings).AddArgument($stop)
        $Ui.SdTask=@{Worker=$worker;Handle=$worker.BeginInvoke();StopPath=$stop};Set-LauncherUiProperty $Ui.ReplaceSd Text 'Cancel SD replacement'
        if($Ui.Tabs){$Ui.Tabs.SelectedTab=$Ui.LogTab};Add-LauncherUiLog "Replacing emulator and saved-backup SD disks from LDPlayer 0.`r`n";Update-LauncherUi
    }catch{$worker.Dispose();throw}
}
function Copy-LauncherSdDisk {
    param([string]$Source,[string]$Stage,[string]$StopPath)
    return [LauncherOfflineSession]::CopyVerified($Source,$Stage,$StopPath,$true)
}
function Get-LauncherSdTarget {
    param($Settings,[int]$Id,[string]$SourceUuid)
    if($Id -le 0){throw 'LDPlayer 0 cannot be a destination.'}
    $vms=Join-Path $Settings.LdPlayerInstallPath 'vms';$root=Join-Path $vms "leidian$Id";$path=Join-Path $root 'sdcard.vmdk'
    Assert-InstanceReplacementDirectory $path $vms
    $vm=Join-Path $root 'leidian.vbox';Assert-InstanceReplacementDirectory $vm $vms
    if(-not [IO.File]::Exists($vm)){throw "LDPlayer $Id has no leidian.vbox. Its SD disk was kept."}
    $xml=[xml]::new();$xml.XmlResolver=$null;$xml.Load($vm);$machine=$xml.SelectSingleNode('//*[local-name()="Machine"]')
    if(-not $machine -or $machine.name -cne "leidian$Id"){throw "LDPlayer $Id VM identity is invalid."}
    $disks=@($machine.SelectNodes('.//*[local-name()="HardDisk"]')|Where-Object{[IO.Path]::GetFileName([string]$_.location) -ieq 'sdcard.vmdk'})
    if($disks.Count -gt 1){throw "LDPlayer $Id has duplicate SD registrations."}
    $uuid=Get-TemplateTargetUuid $SourceUuid 0 $Id
    if($disks.Count){
        $location=[string]$disks[0].location
        $resolved=if([IO.Path]::IsPathRooted($location)){[IO.Path]::GetFullPath($location)}else{[IO.Path]::GetFullPath((Join-Path $root $location))}
        $uuid=([string]$disks[0].uuid).Trim('{}')
        if($resolved -ine [IO.Path]::GetFullPath($path) -or $uuid -notmatch '^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$'){throw "LDPlayer $Id SD registration is invalid."}
    }
    if([IO.File]::Exists($path)){$lock=[IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None);$lock.Dispose()}
    return @{Id=$Id;Target=$path;Uuid=$uuid;VmHash=(Get-FileHash -LiteralPath $vm).Hash;Phase='Pending';Hash=''}
}
function Invoke-LauncherSdReplacement {
    param($Settings,[string]$StopPath)
    $Config=$Settings;$directory=Get-LauncherConfigRoot $Settings.ConfigFilePath;$vms=Join-Path $Settings.LdPlayerInstallPath 'vms'
    $source=Join-Path $vms 'leidian0\sdcard.vmdk';Assert-InstanceReplacementDirectory $source $vms
    $state=Join-Path $Settings.RestoreStateDirectory 'sd-replacement.json';Assert-InstanceReplacementDirectory $state $directory
    $mutexes=@();$held=@();$sourceLock=$null
    try{
        foreach($name in @((Get-LauncherRunPaths $directory).MutexName,$Settings.RestoreMutexName,($Settings.RestoreMutexName+'-NewInstance'))){
            $mutex=[Threading.Mutex]::new($false,$name);$mutexes+=,$mutex;$acquired=$false
            try{$acquired=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$acquired=$true}
            $held+=,$acquired;if(-not $acquired){throw 'Another launcher operation is active. No SD disk was replaced.'}
        }
        Assert-LauncherSdClosed $Settings
        $inventory=Get-BootInventory $Settings
        if(-not $inventory.ContainsKey(0)){throw 'LDPlayer 0 must exist as the SD source.'}
        $ids=@($inventory.Keys|Where-Object{[int]$_ -gt 0}|ForEach-Object{[int]$_}|Sort-Object -Unique)
        if(-not $ids.Count){throw 'No destination emulator exists.'}
        $sourceLock=[IO.File]::Open($source,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
        $sourceHash=(Get-FileHash -LiteralPath $source).Hash;$sourceUuid=(Get-TemplateDiskDescriptor $source).Uuid
        $journal=$null
        if([IO.File]::Exists($state)){$journal=ConvertFrom-Json ([IO.File]::ReadAllText($state))}
        if($journal -and $journal.Phase -ne 'Completed'){
            if($journal.Kind -cne 'TemplateSdReplacement' -or $journal.Token -notmatch '^[a-f0-9]{32}$' -or $journal.SourceHash -ine $sourceHash -or $journal.Length -ne $sourceLock.Length){throw 'The unfinished SD operation has a different template. Restore the original LDPlayer 0 SD disk before resuming.'}
            if($journal.Rows.Count -ne $ids.Count -or (@($journal.Rows|ForEach-Object{[int]$_.Id}|Sort-Object -Unique) -join ',') -cne ($ids -join ',')){throw 'The emulator list changed during SD replacement. Restore the original list before resuming.'}
            $sourceUuid=$journal.SourceUuid
            Write-Host 'Resuming the unfinished SD replacement.'
        }else{
            if(-not $sourceUuid){$sourceUuid=[guid]::NewGuid().ToString()}
            $rows=@();$uuids=@{}
            foreach($id in $ids){
                $row=Get-LauncherSdTarget $Settings $id $sourceUuid
                if($uuids.ContainsKey($row.Uuid.ToLowerInvariant()) -or $row.Uuid -ieq $sourceUuid){throw 'Destination SD registrations reuse a disk UUID. Resolve that registration conflict before replacing disks.'}
                $uuids[$row.Uuid.ToLowerInvariant()]=$true;$rows+=,$row
            }
            $journal=@{Kind='TemplateSdReplacement';Token=[guid]::NewGuid().ToString('N');Phase='Working';SourceHash=$sourceHash;SourceUuid=$sourceUuid;Length=$sourceLock.Length;Rows=$rows}
            $null=[IO.Directory]::CreateDirectory($Settings.RestoreStateDirectory);Write-TemplateStageManifest $state $journal
        }
        if(-not ($journal.PSObject.Properties.Name -contains 'Backups') -and -not ($journal -is [hashtable] -and $journal.ContainsKey('Backups'))){
            $plans=@(Get-LauncherSdBackupPlans $Settings $sourceUuid)
            if($journal -is [hashtable]){$journal.Backups=$plans}else{$journal|Add-Member NoteProperty Backups $plans -Force}
            Write-TemplateStageManifest $state $journal
        }
        Initialize-OfflineDiskNative
        foreach($row in $journal.Rows){
            if([IO.File]::Exists($StopPath)){throw [OperationCanceledException]::new('SD replacement cancelled. Use the same button to resume.')}
            Assert-LauncherSdClosed $Settings
            $current=Get-LauncherSdTarget $Settings ([int]$row.Id) $sourceUuid
            if($row.Target -ine $current.Target -or $row.Uuid -ine $current.Uuid -or $row.VmHash -ine $current.VmHash){throw 'Destination VM registration changed. SD replacement remains unfinished.'}
            $target=$current.Target;$stage=$target+'.sd-replace-'+$journal.Token+'.tmp';Assert-InstanceReplacementDirectory $stage $vms
            if($row.Hash -and $row.Phase -in @('Installing','Completed') -and (Test-DataReplacementDisk $target $journal.Length $row.Hash $row.Uuid)){
                $row.Phase='Completed';Write-TemplateStageManifest $state $journal;continue
            }
            if($row.Phase -eq 'Completed'){throw "LDPlayer $($row.Id) SD changed after it was replaced. The unfinished operation was kept for inspection."}
            Write-Host "LDPlayer $($row.Id): copying and verifying LDPlayer 0 SD disk..."
            if(-not ($row.Hash -and (Test-DataReplacementDisk $stage $journal.Length $row.Hash $row.Uuid))){
                $hash=Copy-LauncherSdDisk $source $stage $StopPath
                if($hash -ine $journal.SourceHash -or (Get-FileHash -LiteralPath $stage).Hash -ine $journal.SourceHash){throw 'The template SD copy did not verify. Destination disk was kept.'}
                Set-TemplateDiskHostUuid $stage $row.Uuid
                $row.Hash=(Get-FileHash -LiteralPath $stage).Hash
                if(-not (Test-DataReplacementDisk $stage $journal.Length $row.Hash $row.Uuid)){throw 'The staged SD disk failed verification.'}
                $row.Phase='Staged';Write-TemplateStageManifest $state $journal
            }
            Assert-LauncherSdClosed $Settings
            $current=Get-LauncherSdTarget $Settings ([int]$row.Id) $sourceUuid
            if($current.VmHash -ine $row.VmHash -or $current.Uuid -ine $row.Uuid){throw 'The destination registration changed before installation.'}
            if([IO.File]::Exists($StopPath)){throw [OperationCanceledException]::new('Stopped before SD installation. Use the same button to resume.')}
            $row.Phase='Installing';Write-TemplateStageManifest $state $journal
            if([IO.File]::Exists($target)){[IO.File]::Replace($stage,$target,[NullString]::Value)}else{[IO.File]::Move($stage,$target)}
            if(-not (Test-DataReplacementDisk $target $journal.Length $row.Hash $row.Uuid)){throw 'Installed SD disk verification failed. The operation remains unfinished.'}
            $row.Phase='Completed';Write-TemplateStageManifest $state $journal
            Write-Host "LDPlayer $($row.Id): SD replacement verified."
        }
        foreach($backup in @($journal.Backups)){Update-LauncherSdBackup $Settings $journal $backup $state $source $StopPath}
        Assert-LauncherSdClosed $Settings
        if(@($journal.Rows|Where-Object{$_.Phase -ne 'Completed'}).Count -or @($journal.Backups|Where-Object{$_.Phase -ne 'Completed'}).Count){throw 'Some SD replacements remain unfinished.'}
        $journal.Phase='Completed';Write-TemplateStageManifest $state $journal
        return @{Count=$journal.Rows.Count;Backups=@($journal.Backups).Count}
    }finally{if($sourceLock){$sourceLock.Dispose()};for($i=$mutexes.Count-1;$i -ge 0;$i--){if($held[$i]){$mutexes[$i].ReleaseMutex()};$mutexes[$i].Dispose()}}
}
function Set-LauncherSdBackupFile {
    param([string]$Stage,[string]$Target)
    [IO.File]::Replace($Stage,$Target,[NullString]::Value)
}
function Update-LauncherUiSdReplacement {
    $task=$Ui.SdTask
    if($task -and -not $task.Completing){
        foreach($entry in @($task.Worker.Streams.Information.ReadAll())){if($entry.MessageData){Add-LauncherUiLog ([string]$entry.MessageData+"`r`n")}}
        if($task.Handle.IsCompleted){
            $task.Completing=$true
            try{
                $result=@($task.Worker.EndInvoke($task.Handle));if($task.Worker.HadErrors){throw $task.Worker.Streams.Error[0].Exception}
                if(-not $result.Count -or -not $result[-1].Count){throw 'SD replacement returned no completed result.'}
                $message="Replaced and verified $($result[-1].Count) emulator SD disks and $($result[-1].Backups) saved SD backups."
                Add-LauncherUiLog ($message+"`r`n");Show-LauncherAppDataNotice $message 'SD replacement complete'
            }catch{
                $message='SD replacement did not finish: '+(Get-LauncherImportFailureMessage $_)+'. Use the button again to resume.';Add-LauncherUiLog ($message+"`r`n")
                if(-not [IO.File]::Exists($task.StopPath)){Show-LauncherAppDataNotice $message 'SD replacement' -Failure}
            }finally{$task.Worker.Dispose();if([IO.File]::Exists($task.StopPath)){[IO.File]::Delete($task.StopPath)};$Ui.SdTask=$null;Set-LauncherUiProperty $Ui.ReplaceSd Text 'Replace all SD cards'}
        }
    }
    if(-not $Ui.ReplaceSd){return}
    $active=[bool]$Ui.SdTask
    Set-LauncherUiProperty $Ui.ReplaceSd Enabled ([bool]($active -or (-not ($Ui.Process -and -not $Ui.Process.HasExited) -and -not (Test-LauncherRunning $Ui.Directory) -and -not $Ui.ExportTask -and -not $Ui.ImportTask -and -not $Ui.ArrangeTask -and -not $Ui.ForceClosePending -and -not $Ui.ForceCloseTask)))
    if($active){
        foreach($name in @('Start','Stop','StopClose','Save','Reload','Reset','ResetCount','SkipRepair','ForceClose','Arrange','ExportData','ImportData','EnableVpnCheck','ServerGroup')){Set-LauncherUiProperty $Ui[$name] Enabled $false}
        foreach($name in @('Settings','ServerLinks','GroupServerLink','EndpointProxy')){Set-LauncherUiProperty $Ui[$name] ReadOnly $true}
        Set-LauncherUiProperty $Ui.Status Text 'Replacing SD disks - all emulators must remain closed'
        Set-LauncherUiProperty $Ui.Workers Text 'Workers: stopped during SD replacement'
    }
}
function Update-LauncherSdBackup {
    param($Settings,$Journal,$Row,[string]$StatePath,[string]$Source,[string]$StopPath)
    $root=Get-DiskBackupRoot $Settings;$folder=Join-Path $root ([string][int]$Row.Id)
    $target=Join-Path $folder 'sdcard.vmdk';$vm=Join-Path $folder 'leidian.vbox';$manifest=Join-Path $folder 'manifest.json'
    $stage=$target+'.sd-replace-'+$Journal.Token+'.tmp';$manifestStage=$manifest+'.sd-replace-'+$Journal.Token+'.tmp'
    foreach($file in @($target,$vm,$manifest,$stage,$manifestStage)){Assert-InstanceReplacementDirectory $file $root}
    if((Get-FileHash -LiteralPath $vm).Hash -ine $Row.VmHash){throw "Backup $($Row.Id) VM registration changed during SD replacement."}
    $manifestHash=(Get-FileHash -LiteralPath $manifest).Hash
    if($manifestHash -ine $Row.OriginalManifestHash -and (-not $Row.ManifestHash -or $manifestHash -ine $Row.ManifestHash)){throw "Backup $($Row.Id) manifest changed during SD replacement."}
    $installed=$Row.Hash -and (Test-DataReplacementDisk $target $Journal.Length $Row.Hash $Row.Uuid)
    if($Row.Phase -eq 'Completed'){
        if(-not $installed -or $manifestHash -ine $Row.ManifestHash){throw "Backup $($Row.Id) changed after SD replacement."};return
    }
    if([IO.File]::Exists($StopPath)){throw [OperationCanceledException]::new('Stopped before updating SD backups.')}
    Assert-LauncherSdClosed $Settings
    Write-Host "Backup $($Row.Id): updating and verifying SD disk..."
    if(-not $installed -and -not ($Row.Hash -and (Test-DataReplacementDisk $stage $Journal.Length $Row.Hash $Row.Uuid))){
        $hash=Copy-LauncherSdDisk $Source $stage $StopPath
        if($hash -ine $Journal.SourceHash -or (Get-FileHash -LiteralPath $stage).Hash -ine $Journal.SourceHash){throw 'The backup SD copy did not verify.'}
        Set-TemplateDiskHostUuid $stage $Row.Uuid;$Row.Hash=(Get-FileHash -LiteralPath $stage).Hash
        if(-not (Test-DataReplacementDisk $stage $Journal.Length $Row.Hash $Row.Uuid)){throw 'The staged backup SD failed verification.'}
    }
    if(-not $Row.NewManifest){
        $Row.NewManifest=ConvertFrom-Json ($Row.OriginalManifest|ConvertTo-Json -Depth 40)
        $Row.NewManifest.Files.'sdcard.vmdk'.Length=[long]$Journal.Length;$Row.NewManifest.Files.'sdcard.vmdk'.Sha256=$Row.Hash
        $Row.NewManifest|Add-Member NoteProperty SdUpdatedUtc ([datetime]::UtcNow.ToString('o')) -Force
    }
    if(-not [IO.File]::Exists($manifestStage)){Write-TemplateStageManifest $manifestStage $Row.NewManifest}
    $stagedManifestHash=(Get-FileHash -LiteralPath $manifestStage).Hash
    if($Row.ManifestHash -and $Row.ManifestHash -ine $stagedManifestHash){throw 'The staged backup manifest changed.'}
    $Row.ManifestHash=$stagedManifestHash;$Row.Phase='Staged';Write-TemplateStageManifest $StatePath $Journal
    Assert-LauncherSdClosed $Settings
    if([IO.File]::Exists($StopPath)){throw [OperationCanceledException]::new('Stopped before backup SD installation.')}
    if((Get-FileHash -LiteralPath $vm).Hash -ine $Row.VmHash -or (Get-FileHash -LiteralPath $manifest).Hash -notin @($Row.OriginalManifestHash,$Row.ManifestHash)){throw 'Backup registration or manifest changed before installation.'}
    if([IO.File]::Exists($target)){$lock=[IO.File]::Open($target,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None);$lock.Dispose()}
    $Row.Phase='Installing';Write-TemplateStageManifest $StatePath $Journal
    if(-not $installed){Set-LauncherSdBackupFile $stage $target}
    if(-not (Test-DataReplacementDisk $target $Journal.Length $Row.Hash $Row.Uuid)){throw 'Installed backup SD verification failed.'}
    if((Get-FileHash -LiteralPath $manifest).Hash -ine $Row.ManifestHash){Set-LauncherSdBackupFile $manifestStage $manifest}
    if((Get-FileHash -LiteralPath $manifest).Hash -ine $Row.ManifestHash){throw 'The SD backup manifest update did not verify.'}
    $verified=Get-DiskBackupEntry $Settings ([int]$Row.Id)
    if(-not $verified -or $verified.Manifest.Files.'sdcard.vmdk'.Sha256 -ine $Row.Hash){throw 'The updated SD backup is not usable.'}
    foreach($file in @($stage,$manifestStage)){if([IO.File]::Exists($file)){[IO.File]::Delete($file)}}
    $Row.Phase='Completed';Write-TemplateStageManifest $StatePath $Journal
    Write-Host "Backup $($Row.Id): SD disk and manifest verified."
}
function Get-LauncherSdBackupPlans {
    param($Settings,[string]$SourceUuid)
    $root=Get-DiskBackupRoot $Settings
    if(-not [IO.Directory]::Exists($root)){return @()}
    foreach($folder in @(Get-ChildItem -LiteralPath $root -Directory|Where-Object{$_.Name -match '^[1-9][0-9]*$'}|Sort-Object {[int]$_.Name})){
        $id=[int]$folder.Name;$backup=Get-DiskBackupEntry $Settings $id
        if(-not $backup){throw "Backup $id is incomplete. Repair it before replacing SD disks."}
        $path=Join-Path $folder.FullName 'sdcard.vmdk';$vm=Join-Path $folder.FullName 'leidian.vbox';$manifest=Join-Path $folder.FullName 'manifest.json'
        foreach($file in @($path,$vm,$manifest)){Assert-InstanceReplacementDirectory $file $root}
        if((Get-FileHash -LiteralPath $path).Hash -ine $backup.Manifest.Files.'sdcard.vmdk'.Sha256){throw "Backup $id SD checksum does not match its manifest."}
        $uuid=(Get-TemplateDiskDescriptor $path).Uuid
        if(-not $uuid){$uuid=Get-TemplateTargetUuid $SourceUuid 0 ([int]$backup.Manifest.SourceId)}
        $xml=[xml]::new();$xml.XmlResolver=$null;$xml.Load($vm);$machine=$xml.SelectSingleNode('//*[local-name()="Machine"]')
        if(-not $machine -or $machine.name -cne "leidian$($backup.Manifest.SourceId)"){throw "Backup $id VM source identity does not match its manifest."}
        $disks=@($machine.SelectNodes('.//*[local-name()="HardDisk"]')|Where-Object{[IO.Path]::GetFileName([string]$_.location) -ieq 'sdcard.vmdk'})
        if($disks.Count -gt 1){throw "Backup $id has duplicate SD registrations."}
        if($disks.Count){$uuid=([string]$disks[0].uuid).Trim('{}')}
        if($uuid -notmatch '^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$'){throw "Backup $id has no valid SD UUID."}
        $lock=[IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None);$lock.Dispose()
        @{Id=$id;Uuid=$uuid;VmHash=(Get-FileHash -LiteralPath $vm).Hash;OriginalManifestHash=(Get-FileHash -LiteralPath $manifest).Hash;OriginalManifest=$backup.Manifest;NewManifest=$null;ManifestHash='';Hash='';Phase='Pending'}
    }
}



function Test-LauncherServerGroupId {
    param($Settings,[int]$Id)
    if(-not $Settings.LauncherServerGroup){return $true}
    if($Settings.LauncherGroupIds -contains $Id){return $true}
    if($Settings.ExcludedLdPlayerIds -contains $Id){return $false}
    $origin=Get-InstanceReplacementOrigin $Id (Read-InstanceReplacementHistory $Settings)
    return ($Settings.LauncherGroupOrigins -contains $origin)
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
function Get-LauncherBatchAssignments {
    param($Settings)
    $size=0
    if(-not [int]::TryParse([string]$Settings.EmulatorsPerServerLink,[ref]$size) -or $size -lt 1 -or $size -gt 1000){throw 'EmulatorsPerServerLink must be a whole number from 1 to 1000.'}
    $all=$Settings.Clone();$all.LauncherServerGroup=0
    $finishing=@(Get-AllLauncherPendingReplacements $all|Where-Object{$_.Phase -in @('Installed','Ready') -and $all.ExcludedLdPlayerIds -notcontains [int]$_.NewId}|ForEach-Object{[int]$_.OldId})
    $all.LdPlayerIds=@(Get-SelectedLdPlayerIds $all|Where-Object{$all.ExcludedLdPlayerIds -notcontains [int]$_ -or $finishing -contains [int]$_})
    $history=Read-InstanceReplacementHistory $all
    $position=0;$positions=@{}
    foreach($id in @($all.LdPlayerIds|Sort-Object -Unique|Sort-Object {Get-InstanceReplacementOrigin ([int]$_) $history})){
        $origin=Get-InstanceReplacementOrigin ([int]$id) $history
        if(-not $positions.ContainsKey($origin)){$positions[$origin]=$position;$position++}
        [pscustomobject]@{InstanceId=[int]$id;GroupNumber=(1+[int][math]::Floor($positions[$origin]/[double]$size))}
    }
}
function Assert-LauncherGroupServerLink {
    param([string]$Link,[switch]$Required)
    if([string]::IsNullOrWhiteSpace($Link)){if($Required){throw 'Enter a group server link before starting a selected group.'};return}
    $uri=$null
    if(-not [Uri]::TryCreate($Link,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -ne 'https' -or $Link -match '[\r\n]'){throw 'The group server link must be one complete https link.'}
}
function Initialize-LauncherServerGroup {
    param($Settings,[string]$Selection=$env:LAUNCHER_SERVER_LINK_GROUP)
    if($env:LAUNCHER_VPN_ONLY -eq '1'){$Settings.LauncherVpnOnly=$true;$Settings.LauncherServerGroup=0;return}
    if([string]::IsNullOrWhiteSpace($Selection) -or $Selection -eq '0'){return}
    $number=0
    if(-not [int]::TryParse($Selection,[ref]$number) -or $number -lt 1){throw 'Choose a valid emulator group or All emulators.'}
    Assert-LauncherGroupServerLink ([string]$Settings.GroupServerLink) -Required
    $assignments=@(Get-LauncherBatchAssignments $Settings|Where-Object{$_.GroupNumber -eq $number})
    if(-not $assignments.Count){throw "Group $number has no available, included emulators. Refresh the group selection."}
    $history=Read-InstanceReplacementHistory $Settings
    $Settings.LauncherGroupIds=@($assignments|ForEach-Object{[int]$_.InstanceId})
    $Settings.LauncherGroupOrigins=@($Settings.LauncherGroupIds|ForEach-Object{Get-InstanceReplacementOrigin $_ $history}|Sort-Object -Unique)
    $Settings.LauncherServerGroup=$number;$Settings.LdPlayerIds=@($Settings.LauncherGroupIds)
    Write-Host ("Group $number selected. Emulators: "+(($Settings.LauncherGroupIds|Sort-Object) -join ', ')+'. Using the group server link.')
}
function Get-LauncherBatchUiSettings {
    $overrides=@{}
    foreach($row in $Ui.Settings.Rows){if($row.Tag -in @('LdPlayerInstallPath','LdConsolePath','ExcludedLdPlayerIds','EmulatorsPerServerLink')){$overrides[[string]$row.Tag]=[string]$row.Cells[1].Value}}
    $settings=Get-LauncherWindowLayoutSettings $Ui.ConfigPath $overrides
    $values=Read-LauncherUiConfig $Ui.ConfigPath
    $settings.EmulatorsPerServerLink=if($overrides.ContainsKey('EmulatorsPerServerLink')){$overrides.EmulatorsPerServerLink}else{$values.EmulatorsPerServerLink}
    $hash=[Security.Cryptography.SHA256]::Create()
    try{$digest=[BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes([IO.Path]::GetFullPath($settings.LdPlayerInstallPath).ToLowerInvariant()))).Replace('-','').Substring(0,24)}finally{$hash.Dispose()}
    $settings.RestoreStateDirectory=Join-Path (Get-LauncherConfigRoot $Ui.ConfigPath) ('restore\'+$digest)
    return $settings
}
function Get-LauncherGroupWindowLayoutPlan {
    param([object[]]$Windows,$WorkArea,[int[]]$GroupIds=@())
    if(-not $Windows.Count){return @()}
    $ids=if($GroupIds.Count){@($GroupIds|Sort-Object -Unique)}else{@($Windows|ForEach-Object{[int]$_.Id}|Sort-Object -Unique)}
    $visible=@{};foreach($window in $Windows){$visible[[int]$window.Id]=$window}
    $rows=[math]::Min(2,$ids.Count)
    $topCount=[int][math]::Ceiling($ids.Count/2.0);$index=0
    $width=[int][math]::Floor($WorkArea.Width/[double]$topCount)
    $height=[int][math]::Floor($WorkArea.Height/[double]$rows)
    if($width -le 32 -or $height -le 36){throw 'The selected group has too many windows to fit on this screen.'}
    foreach($window in $Windows){if($width -lt [int]$window.MinWidth -or $height -lt [int]$window.MinHeight){throw 'This group cannot fit in two rows at LDPlayer''s minimum window size. Use fewer emulators in the group.'}}
    for($row=0;$row -lt $rows;$row++){
        $count=if($row -eq 0){$topCount}else{$ids.Count-$topCount}
        $top=$row*$height
        for($column=0;$column -lt $count;$column++){
            $id=[int]$ids[$index++];$left=$column*$width
            if(-not $visible.ContainsKey($id)){continue};$window=$visible[$id]
            [pscustomobject]@{Id=[int]$window.Id;Handle=$window.Handle;ProcessId=$window.ProcessId;X=([int]$WorkArea.Left+$left);Y=([int]$WorkArea.Top+$top);Width=$width;Height=$height}
        }
    }
}
function Get-AllLauncherPendingReplacements {
    param($Settings)
    $paths=Get-InstanceReplacementPaths $Settings
    if(-not $paths -or -not [IO.Directory]::Exists($paths.State)){return @()}
    foreach($file in @(Get-ChildItem -LiteralPath $paths.State -Filter 'replacement-*.json' -File)){
        $entry=ConvertFrom-Json ([IO.File]::ReadAllText($file.FullName))
        if($entry.Kind -cne 'InstanceReplacement' -or $entry.OldId -le 0 -or $entry.NewId -le $entry.OldId -or $file.Name -cne "replacement-$($entry.OldId).json"){throw 'An instance replacement journal is invalid; replacement was postponed.'}
        if(Test-InstanceReplacementPending $entry){$entry}
    }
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
function Get-AllLauncherServerAssignments {
    param($Settings)
    $position=0
    $history=Read-InstanceReplacementHistory $Settings
    $positions=@{}
    $assigned=New-Object 'System.Collections.Generic.List[object]'
    foreach ($id in ($Settings.LdPlayerIds | Sort-Object -Unique | Sort-Object {Get-InstanceReplacementOrigin ([int]$_) $history})) {
        $origin=Get-InstanceReplacementOrigin ([int]$id) $history
        if(-not $positions.ContainsKey($origin)){$positions[$origin]=$position;$position++}
        $linkIndex=[int][math]::Floor($positions[$origin] / $Settings.EmulatorsPerServerLink)
        if ($linkIndex -ge $Settings.ServerLinks.Count) {
            Write-Host "Skipping LDPlayer $id : no server link remains within the $($Settings.EmulatorsPerServerLink)-emulator limit. Add another ServerLink entry."
        }
        else {
            $assigned.Add([pscustomobject]@{InstanceId=$id;ServerLink=$Settings.ServerLinks[$linkIndex];LinkNumber=($linkIndex+1)})
        }
    }
    return @($assigned.ToArray()|Sort-Object InstanceId)
}
function Update-LauncherBatchInventory {
    if($Ui.BatchInventoryTask){
        $task=$Ui.BatchInventoryTask
        if(-not $task.Handle.IsCompleted){return}
        try{
            $entries=@($task.Worker.EndInvoke($task.Handle));if($task.Worker.HadErrors){throw $task.Worker.Streams.Error[0]}
            $Ui.BatchGroupCount=if($entries.Count){[int]($entries|Measure-Object GroupNumber -Maximum).Maximum}else{0}
            $Ui.BatchInventoryError=''
        }catch{$Ui.BatchInventoryError=$_.Exception.Message}
        finally{$task.Worker.Dispose();$Ui.BatchInventoryTask=$null}
    }
    try{$settings=Get-LauncherBatchUiSettings}catch{return}
    $fingerprint=$settings|ConvertTo-Json -Compress
    if($fingerprint -ceq $Ui.BatchInventoryFingerprint -and [datetime]::UtcNow -lt $Ui.NextBatchInventory){return}
    $Ui.BatchInventoryFingerprint=$fingerprint;$Ui.NextBatchInventory=[datetime]::UtcNow.AddSeconds(15)
    $names=@('Get-LauncherBatchAssignments','Get-LauncherBatchNativeListing','Get-SelectedLdPlayerIds','Get-AllLauncherPendingReplacements','Test-InstanceReplacementPending','Test-LauncherServerGroupId','Get-InstanceReplacementPaths','Get-LauncherConfigRoot','Read-InstanceReplacementHistory','Get-InstanceReplacementOrigin')
    $definitions=foreach($name in $names){'function '+$name+" {`n"+(Get-Command $name -CommandType Function).Definition+"`n}"}
    $worker=[Management.Automation.PowerShell]::Create()
    try{
        $code='param($Definitions,$Settings) $ErrorActionPreference="Stop"; . ([scriptblock]::Create($Definitions)); function Invoke-Ld {param($Arguments) Get-LauncherBatchNativeListing $Settings}; Get-LauncherBatchAssignments $Settings'
        $null=$worker.AddScript($code).AddArgument(($definitions -join "`n")).AddArgument($settings)
        $Ui.BatchInventoryTask=@{Worker=$worker;Handle=$worker.BeginInvoke()}
    }catch{$worker.Dispose();$Ui.BatchInventoryError=$_.Exception.Message}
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
    $value=ConvertFrom-Json ([IO.File]::ReadAllText($path))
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
    if(-not $InventoryOnly -and $Id -gt 0 -and @(Get-ReplacementSourceHostProcesses -Settings $Settings -OldId $Id -Inventory $inventory).Count){throw "LDPlayer $Id still has a background process. Its launch settings were not changed."}
}

function Apply-LauncherLaunchConfig {
    param($Settings=$Config,[int]$Id=$InstanceIndex)
    $set=if($Settings.LauncherVpnOnly){1}elseif($Settings.LauncherServerGroup){2}else{1}
    Apply-LauncherInstanceConfig $Settings $Id "leidian0-template-$set.config"
}

function Apply-LauncherInstanceConfig {
    param($Settings,[int]$Id,[string]$Name,[switch]$BeforeBackup)
    if($Id -lt 0){throw 'Invalid emulator ID for settings.'}
    if($BeforeBackup){Assert-AllBackupEmulatorsClosed $Settings}else{Assert-LauncherInstanceConfigClosed $Settings $Id}
    $template=Read-LauncherLdConfigTemplate $Settings $Name
    $path=Join-Path $Settings.LdPlayerInstallPath "vms\config\leidian$Id.config"
    $current=ConvertFrom-Json ([IO.File]::ReadAllText($path))
    foreach($property in $template.PSObject.Properties){
        $key=$property.Name
        if($key -match '^(?:propertySettings\.|statusSettings\.(?:playerName|shared)|basicSettings\.(?:isForstStart|standaloneSysVmdk)$)'){continue}
        $value=$property.Value
        if($value -is [string]){$value=$value -replace '(?i)leidian0(?=[\\/."\s]|$)',("leidian$Id")}
        $current|Add-Member NoteProperty $key $value -Force
    }
    $current|Add-Member NoteProperty 'basicSettings.rootMode' $false -Force
    $current|Add-Member NoteProperty 'basicSettings.autoRun' $false -Force
    if($BeforeBackup){Assert-AllBackupEmulatorsClosed $Settings}else{Assert-LauncherInstanceConfigClosed $Settings $Id -InventoryOnly}
    Set-LauncherLdConfigFile $path $current
    $phase=if($BeforeBackup){'backup'}else{'launch'}
    Write-Host "LDPlayer $Id settings: $Name applied before $phase."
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
        $current=if([IO.File]::Exists($path)){ConvertFrom-Json ([IO.File]::ReadAllText($path))}else{[pscustomobject]@{}}
        foreach($property in $template.PSObject.Properties){$current|Add-Member NoteProperty $property.Name $property.Value -Force}
        Assert-AllBackupEmulatorsClosed $Settings
        Close-LauncherMultiInstanceManagers $directories
        Set-LauncherLdConfigFile $path $current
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
        'MaxLoadingInstances'='10'
        'LoadingInstanceThreshold'='10'
        'MaxLoadingInstancesAboveThreshold'='4'
        'AutoRestartHours'='3'
        'PostSyncDelay'='20'
        'InstanceLaunchDelay'='5'
        'InstanceRelaunchDelay'='5'
        'ExcludedLdPlayerIds'='0'
        'LogSnapshotLdPlayerId'=''
        'LdPlayerInstallPath'='C:\LDPlayer\LDPlayer9'
        'LdPlayerOpenTimeout'='60'
        'LauncherOpenTimeout'='60'
        'GameJoinTimeout'='240'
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
        'RobloxEndpointProxy'=''
        'InstanceOpenTimeoutLimit'='2'
        'AppCrashLimit'='2'
        'PackageCheckFailuresBeforeRestart'='1'
        'PackageCheckRecoveryCyclesBeforeRestore'='2'
        'RecoveryMode'='Template'
        'RecoveryTemplateId'='0'
        'PackageCheckRetryDelay'='10'
        'MaxReplacingInstances'='1'
        'AppStateRecoveryTimeout'='15'
        'AppAttemptFailureLimit'='2'
        'InstancesPerRow'='10'
        'ResetInstanceCount'='20'
        'SkipRepairNextStart'='1'
        'GroupServerLink'=''
        'VpnPollInterval'='2'
        'VpnFailuresBeforeDataReplacement'='2'
        'PiaProtectedTimeout'='30'
        'PiaServerGroup'=''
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
    if($Ui.RandomTextTask){throw 'Wait for random typing to finish or cancel it first.'}

    if($Ui.SdTask){throw 'Wait for SD replacement to finish or cancel it first.'}

    if($Ui.ImportTask){throw 'Wait for app-data import to finish or cancel it first.'}
    if($Ui.ExportTask){[IO.File]::WriteAllText($Ui.ExportTask.StopPath,'stop');Set-LauncherUiProperty $Ui.ExportData Text 'Cancelling export...';Set-LauncherUiProperty $Ui.ExportData Enabled $false;return}
    if(($Ui.Process -and -not $Ui.Process.HasExited) -or (Test-LauncherRunning $Ui.Directory) -or $Ui.ForceClosePending -or $Ui.ForceCloseTask -or $Ui.ArrangeTask){throw 'Stop the tool and wait for other operations before exporting app data.'}
    $settings=Read-FlowConfig $Ui.ConfigPath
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
        Add-LauncherUiLog "Exporting login data and preferences from saved backups; known game assets are excluded.`r`n"
        Update-LauncherUi
    }catch{$worker.Dispose();throw}
}
function Receive-LauncherOfflineToolFile {
    param([string]$Uri,[string]$Destination,[string]$StopPath)
    $client=[Net.WebClient]::new()
    try{
        $job=$client.DownloadFileTaskAsync($Uri,$Destination);$watch=[Diagnostics.Stopwatch]::StartNew()
        while(-not $job.IsCompleted){
            if([IO.File]::Exists($StopPath)){$client.CancelAsync();throw [OperationCanceledException]::new('Portable tool download cancelled. No emulator was changed.')}
            if($watch.Elapsed.TotalSeconds -gt 60){$client.CancelAsync();throw 'Portable tool download timed out. No emulator was changed.'}
            Start-Sleep -Milliseconds 100
        }
        $null=$job.GetAwaiter().GetResult()
    }finally{$client.Dispose()}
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
    foreach($property in $expected.Files.PSObject.Properties){$path=Join-Path $tools $property.Name;Assert-InstanceReplacementDirectory $path $directory;if(-not [IO.File]::Exists($path) -or (Get-FileHash -LiteralPath $path).Hash -ine $property.Value){$valid=$false;break}}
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
                Receive-LauncherOfflineToolFile ('https://mirrors.kernel.org/sourceware/cygwin/'+$package.path) $archive $StopPath
                if((Get-FileHash -LiteralPath $archive -Algorithm SHA512).Hash -ine $package.sha512){throw ('Portable tool package verification failed: '+$package.name)}
                Expand-LauncherOfflineToolPackage $seven $archive $layer $tools $stage $expected $package.path $package.name $StopPath
            }
            $notice=Join-Path $tools 'NOTICE';if([IO.File]::Exists($notice)){[IO.File]::Copy($notice,(Join-Path $tools 'e2fsprogs-NOTICE.txt'),$true);[IO.File]::Delete($notice)}
        }finally{Assert-InstanceReplacementDirectory $stage $directory;if([IO.Directory]::Exists($stage)){foreach($item in @(Get-ChildItem -LiteralPath $stage -Recurse -Force)){Assert-InstanceReplacementDirectory $item.FullName $directory};[IO.Directory]::Delete($stage,$true)}}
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
    $root=[IO.Path]::GetFullPath($ExportDirectory).TrimEnd('\');Assert-InstanceReplacementDirectory $root ([IO.Path]::GetPathRoot($root))
    $launcher=(Get-LauncherConfigRoot $Settings.ConfigFilePath)
    foreach($folder in @('backup','restore','app-data')){$cleared=[IO.Path]::GetFullPath((Join-Path $launcher $folder));if($root -ieq $cleared -or $root.StartsWith($cleared+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Keep the selected export outside backup, restore and app-data because import resets those folders.'}}
    $path=Join-Path $root 'export.json';Assert-InstanceReplacementDirectory $path $root
    if(-not [IO.File]::Exists($path)){throw 'Select a completed app-data-export folder containing export.json.'}
    $manifest=ConvertFrom-Json ([IO.File]::ReadAllText($path))
    $recover=$manifest.State -ceq 'Incomplete' -and [bool]$manifest.CompletedUtc -and [IO.Path]::GetFileName($root).EndsWith('.incomplete',[StringComparison]::OrdinalIgnoreCase)
    if(($manifest.State -cne 'Complete' -and -not $recover) -or $manifest.Kind -notin @('EmulatorAppDataExport','CurrentEmulatorAppDataExport') -or $manifest.Version -notin @(1,2,3)){throw 'This export is incomplete or unsupported.'}
    $groups=@{};$seen=@{}
    foreach($app in $manifest.Apps){
        if([string]$app.EmulatorId -notmatch '^(0|[1-9][0-9]{0,8})$' -or $Settings.GamePackages -notcontains [string]$app.Package){throw 'Exported IDs/packages do not match this launcher configuration.'}
        $id=[int]$app.EmulatorId;$package=[string]$app.Package;$key="$id/$package";$relative="$key/app-data.tar"
        if($seen.ContainsKey($key) -or [string]$app.Archive -cne $relative -or [string]$app.Sha256 -notmatch '^[A-Fa-f0-9]{64}$'){throw 'Export contains duplicate or invalid archive records.'}
        $seen[$key]=$true;$archive=Join-Path $root $relative;Assert-InstanceReplacementDirectory $archive $root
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
    Receive-LauncherOfflineToolFile 'https://github.com/facebook/zstd/releases/download/v1.5.7/zstd-v1.5.7-win64.zip' $zipPath $StopPath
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
    $quote={param($value)[LauncherImportArchive]::Quote(([string]$value).Replace('\','/'))}
    $importLabel=if($Settings.ImportCurrentId){"LDPlayer $($Settings.ImportCurrentId) / $Package"}else{$Package}
    $raw=Join-Path $Work 'partition.ext4';$context=Join-Path $Work 'context.bin';$commands=Join-Path $Work 'commands.txt'
    $before=[IO.FileInfo]$DiskPath;$sourceLength=$before.Length;$sourceTicks=$before.LastWriteTimeUtc.Ticks
    $disk=[LauncherOfflineDisk]::new($DiskPath)
    Write-LauncherImportPhase ($importLabel+': preparing offline filesystem copy')
    try{$owners=$disk.ImportOwners($Package);$removals=$disk.ImportRemovalList($Package);$disk.CreateEditablePartition($raw,$StopPath)}finally{$disk.Dispose()}
    $checker=Join-Path $Tools 'e2fsck.exe';$debug=Join-Path $Tools 'debugfs.exe'
    Repair-LauncherImportFilesystemCopy $Tools $raw $Work $StopPath ('Template copy for '+$Package)
    $getContext='ea_get -f '+(& $quote $context)+' '+(& $quote ('/data/'+$Package))+' security.selinux'
    [IO.File]::WriteAllText($commands,$getContext+"`n",[Text.UTF8Encoding]::new($false))
    $label=Invoke-LauncherOfflineTool $debug @('-f',$commands,$raw) $Work $StopPath
    if($label.ExitCode -or -not [IO.File]::Exists($context) -or ([IO.FileInfo]$context).Length -le 0){throw "LDPlayer 0 has no readable SELinux context for $Package. Initialize both apps once in template 0, then close it before importing."}
    $labels=@{};$labels['data/'+$Package]=$context
    foreach($root in @(('user_de/0/'+$Package),('media/0/Android/data/'+$Package),('media/0/Android/media/'+$Package),('media/0/Android/obb/'+$Package))){
        if(-not @($Entries|Where-Object {$_.Path -ceq $root -or $_.Path.StartsWith($root+'/',[StringComparison]::Ordinal)}).Count){continue}
        $probe=Join-Path $Work ('context-'+$labels.Count+'.bin');$reader=[LauncherOfflineDisk]::new($DiskPath)
        try{$candidate=$root;while(-not $reader.ImportPathExists($candidate) -and $candidate.Contains('/')){$candidate=$candidate.Substring(0,$candidate.LastIndexOf('/'))}}finally{$reader.Dispose()}
        $command='ea_get -f '+(& $quote $probe)+' '+(& $quote ('/'+$candidate))+' security.selinux';[IO.File]::WriteAllText($commands,$command+"`n",[Text.UTF8Encoding]::new($false))
        $null=Invoke-LauncherOfflineTool $debug @('-f',$commands,$raw) $Work $StopPath
        if(-not [IO.File]::Exists($probe) -or ([IO.FileInfo]$probe).Length -le 0){throw "Template security labels for $root are unavailable. Import remains incomplete."}
        $labels[$root]=$probe
    }
    $lines=[Collections.Generic.List[string]]::new();foreach($line in $removals){$lines.Add($line)}
    $known=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $reader=[LauncherOfflineDisk]::new($DiskPath)
    try{
        foreach($entry in $Entries){$parent=$entry.Path;while($parent.Contains('/')){$parent=$parent.Substring(0,$parent.LastIndexOf('/'));if($reader.ImportPathExists($parent)){$null=$known.Add($parent)}}}
    }finally{$reader.Dispose()}
    foreach($prefix in @('data/','user_de/0/','media/0/Android/data/','media/0/Android/media/','media/0/Android/obb/')){$root=$prefix+$Package;foreach($path in @($known)){if($path -ceq $root -or $path.StartsWith($root+'/',[StringComparison]::Ordinal)){$null=$known.Remove($path)}}}
    foreach($entry in @($Entries|Sort-Object {$_.Path.Split('/').Count},Path)){
        $parts=$entry.Path.Split('/');$parent=''
        for($i=0;$i -lt $parts.Count-1;$i++){$parent=if($parent){$parent+'/'+$parts[$i]}else{$parts[$i]};if($known.Add($parent)){$lines.Add('mkdir '+(& $quote ('/'+$parent)))}}
        $destination=& $quote ('/'+$entry.Path)
        if($entry.Type -eq '5'){if($known.Add($entry.Path)){$lines.Add('mkdir '+$destination)}}
        elseif($entry.Type -eq '2'){$lines.Add('symlink '+$destination+' '+(& $quote $entry.Link))}
        else{$at=$entry.Path.LastIndexOf('/');$lines.Add('cd '+(& $quote ('/'+$entry.Path.Substring(0,$at))));$lines.Add('write '+(& $quote $entry.Content)+' '+(& $quote $entry.Path.Substring($at+1)));$lines.Add('cd /')}
    }
    $sourceRoot=@($Entries|Where-Object {$_.Path -ceq ('data/'+$Package)})[0]
    foreach($entry in $Entries){
        $destination=& $quote ('/'+$entry.Path);$uid=if($entry.Uid -eq $sourceRoot.Uid){$owners[0]}else{$entry.Uid};$gid=if($entry.Gid -eq $sourceRoot.Gid){$owners[1]}else{$entry.Gid}
        foreach($field in @(@('mode',('0'+[Convert]::ToString(($entry.Mode -bor $(if($entry.Type -eq '5'){0x4000}elseif($entry.Type -eq '2'){0xa000}else{0x8000})),8))),@('uid',[string]$uid),@('gid',[string]$gid),@('mtime',[string]$entry.Modified))){$lines.Add('set_inode_field '+$destination+' '+$field[0]+' '+$field[1])}
        $labelRoot=@($labels.Keys|Where-Object {$entry.Path -ceq $_ -or $entry.Path.StartsWith($_+'/',[StringComparison]::Ordinal)}|Sort-Object Length -Descending|Select-Object -First 1)
        if($labelRoot.Count){$lines.Add('ea_set -f '+(& $quote $labels[$labelRoot[0]])+' '+$destination+' security.selinux')}
    }
    [IO.File]::WriteAllText($commands,($lines -join "`n")+"`n",[Text.UTF8Encoding]::new($false))
    Write-LauncherImportPhase ($importLabel+': writing '+@($Entries|Where-Object{$_.Type -eq '0'}).Count+' files')
    $result=Invoke-LauncherOfflineTool $debug @('-w','-f',$commands,$raw) $Work $StopPath
    if($result.ExitCode){throw 'The offline app-data write failed.'}
    Repair-LauncherImportFilesystemCopy $Tools $raw $Work $StopPath ('Restored app data for '+$Package)
    $now=[IO.FileInfo]$DiskPath;if($now.Length -ne $sourceLength -or $now.LastWriteTimeUtc.Ticks -ne $sourceTicks){throw 'The target disk changed while import was preparing. Keep every emulator closed and resume this import.'}
    Write-LauncherImportPhase ($importLabel+': saving restored data to the new disk')
    [LauncherOfflineDisk]::ApplyEditablePartition($DiskPath,$raw,$StopPath)
    $reader=[LauncherOfflineDisk]::new($DiskPath)
    try{
        Write-LauncherImportPhase ($importLabel+': verifying imported files')
        $reader.VerifyImported($Entries,$Package,$owners[0],$owners[1],$StopPath)
        $actual=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal);foreach($line in $reader.ImportRemovalList($Package)){$null=$actual.Add($line)}
        $expected=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal);foreach($entry in $Entries){$null=$expected.Add($(if($entry.Type -eq '5'){'rmdir '}else{'rm '})+(& $quote ('/'+$entry.Path)))}
        if(-not $actual.SetEquals($expected)){throw 'Old template app data remained or restored files were missing. This import was not marked complete.'}
    }finally{$reader.Dispose()}
    foreach($file in @($raw,$commands)+@($labels.Values)){if([IO.File]::Exists($file)){[IO.File]::Delete($file)}}
}
function Invoke-LauncherAppDataExport {
    param($Settings,[string]$StopPath)
    $Config=$Settings;$directory=(Get-LauncherConfigRoot $Settings.ConfigFilePath)
    $paths=Get-LauncherRunPaths $directory
    $mutex=[Threading.Mutex]::new($false,$paths.MutexName);$held=$false
    $commit=[Threading.Mutex]::new($false,($Settings.RestoreMutexName+'-NewInstance'));$commitHeld=$false
    $stage='';$manifest=$null
    try{
        try{$held=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$held=$true}
        try{$commitHeld=$commit.WaitOne(0)}catch [Threading.AbandonedMutexException]{$commitHeld=$true}
        if(-not $held -or -not $commitHeld){throw 'Stop the tool and wait for instance replacement to finish before exporting.'}
        Initialize-OfflineDiskNative
        Initialize-LauncherAppExportNative
        Assert-LauncherAppDataInstancesClosed $Settings 'exporting app data'
        $backupRoot=Get-DiskBackupRoot $Settings
        $ids=@(Get-ChildItem -LiteralPath $backupRoot -Directory -ErrorAction Stop|Where-Object{$_.Name -match '^(0|[1-9][0-9]*)$' -and $Settings.ExcludedLdPlayerIds -notcontains [int]$_.Name}|ForEach-Object{[int]$_.Name}|Sort-Object)
        if(-not $ids.Count){throw 'No included emulator backup was found. Check the backup folder and excluded IDs.'}
        $vms=Join-Path $Settings.LdPlayerInstallPath 'vms'
        $sources=@{}
        foreach($id in $ids){
            $backup=Get-DiskBackupEntry $Settings $id
            if(-not $backup){throw "Backup $id is incomplete. No export was started."}
            $sources[[int]$id]=@{Path=(Join-Path $backup.Directory 'data.vmdk');Hash=$backup.Manifest.Files.'data.vmdk'.Sha256}
        }
        $destinationRoot=[IO.Path]::GetFullPath($directory)
        if(-not [IO.Directory]::Exists($destinationRoot)){throw 'The launcher folder is unavailable.'}
        Assert-InstanceReplacementDirectory $destinationRoot ([IO.Path]::GetPathRoot($destinationRoot))
        $vmsRoot=[IO.Path]::GetFullPath($vms).TrimEnd('\')
        if($destinationRoot.TrimEnd('\').Equals($vmsRoot,[StringComparison]::OrdinalIgnoreCase) -or $destinationRoot.StartsWith($vmsRoot+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Choose an export folder outside the LDPlayer vms folder.'}
        $name='app-data-export-'+[datetime]::Now.ToString('yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N').Substring(0,8)
        $final=Join-Path $destinationRoot $name;$stage=$final
        $null=[IO.Directory]::CreateDirectory($stage);Protect-DiskBackupDirectory $stage
        [IO.File]::WriteAllText((Join-Path $stage 'export.incomplete'),'Export is incomplete. Do not import unless export.json is marked Complete.',[Text.UTF8Encoding]::new($false))
        $manifest=@{Version=3;Kind='EmulatorAppDataExport';Profile='SessionPreferencesNoKnownAssetsV1';State='Exporting';StartedUtc=[datetime]::UtcNow.ToString('o');EmulatorIds=$ids;Packages=@($Settings.GamePackages);Source='Saved backup data.vmdk files';Apps=@()}
        Write-TemplateStageManifest (Join-Path $stage 'export.json') $manifest
        $total=$ids.Count*$Settings.GamePackages.Count;$done=0
        foreach($id in $ids){
            if([IO.File]::Exists($StopPath)){throw [OperationCanceledException]::new('App-data export cancelled.')}
            $source=$sources[[int]$id];$disk=[LauncherOfflineDisk]::new($source.Path)
            try{
                if((Get-FileHash -LiteralPath $source.Path).Hash -ine $source.Hash){throw "Backup $id data.vmdk failed verification. No complete export was published."}
                foreach($package in $Settings.GamePackages){
                    if([IO.File]::Exists($StopPath)){throw [OperationCanceledException]::new('App-data export cancelled.')}
                    Write-Host "Exporting LDPlayer $id / $package ($($done+1)/$total)..."
                    $folder=Join-Path $stage "$id\$package";$null=[IO.Directory]::CreateDirectory($folder)
                    $part=Join-Path $folder 'app-data.tar.partial'
                    $result=$disk.ExportApp($package,$part,$StopPath)
                    $archive=Join-Path $folder 'app-data.tar';[IO.File]::Move($part,$archive)
                    $entry=@{EmulatorId=[int]$id;Package=$package;Archive="$id/$package/app-data.tar";Sha256=$result.Sha256;Files=$result.Files;Directories=$result.Directories;Links=$result.Links;Bytes=$result.Bytes;ArchiveBytes=$result.ArchiveBytes}
                    $manifest.Apps+=@($entry);$done++
                    Write-TemplateStageManifest (Join-Path $stage 'export.json') $manifest
                }
            }finally{$disk.Dispose()}
        }
        if([IO.File]::Exists($StopPath)){throw [OperationCanceledException]::new('App-data export cancelled.')}
        $readme="App data exported from saved backup data.vmdk files.`r`n`r`nEach emulator ID/app package folder contains app-data.tar. Login data, databases, preferences, script workspaces and files of uncertain purpose are retained. Known app/code/WebView caches, decompressed Roblox model caches, game logs, native libraries and OBB game assets are excluded. Preference files and script/workspace folders inside a cache are retained. Android paths inside the archives are relative to the data partition; permissions, owners and symbolic links are preserved.`r`n`r`nOnly files stored in data.vmdk are included. Separate sdcard.vmdk contents and unrelated shared folders are not included. These archives can contain account sessions and private app data. Keep this folder private.`r`n`r`nexport.json lists the exported archives and SHA-256 hashes. No emulator was opened, no root/ADB command was used, and source disks were not changed.`r`n"
        [IO.File]::WriteAllText((Join-Path $stage 'README.txt'),$readme,[Text.UTF8Encoding]::new($false))
        $manifest.State='Complete';$manifest.CompletedUtc=[datetime]::UtcNow.ToString('o');Write-TemplateStageManifest (Join-Path $stage 'export.json') $manifest
        try{[IO.File]::Delete((Join-Path $stage 'export.incomplete'))}catch{Write-Host 'Export verified. The old incomplete marker could not be removed; export.json confirms completion.'}
        Write-Host "App-data export complete: $done apps from $($ids.Count) emulators."
        return @{Directory=$final;Emulators=$ids.Count;Apps=$done}
    }catch{
        if($stage -and [IO.Directory]::Exists($stage) -and $manifest){
            try{$manifest.State=if([IO.File]::Exists($StopPath)){'Cancelled'}else{'Incomplete'};$manifest.Error=$_.Exception.Message;Write-TemplateStageManifest (Join-Path $stage 'export.json') $manifest}catch{}
        }
        throw
    }finally{if($commitHeld){$commit.ReleaseMutex()};$commit.Dispose();if($held){$mutex.ReleaseMutex()};$mutex.Dispose()}
}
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
    if($Ui.RandomTextTask){throw 'Wait for random typing to finish or cancel it first.'}

    if($Ui.SdTask){throw 'Wait for SD replacement to finish or cancel it first.'}

    if($Ui.ImportTask){[IO.File]::WriteAllText($Ui.ImportTask.StopPath,'stop');Set-LauncherUiProperty $Ui.ImportData Text 'Cancelling import...';return}
    if($Ui.ExportTask -or ($Ui.Process -and -not $Ui.Process.HasExited) -or (Test-LauncherRunning $Ui.Directory) -or $Ui.ForceClosePending -or $Ui.ForceCloseTask -or $Ui.ArrangeTask){throw 'Stop other launcher operations before importing.'}
    $settings=Read-FlowConfig $Ui.ConfigPath;$reset=Get-LauncherResetSettings $Ui.ConfigPath;foreach($key in $reset.Keys){$settings[$key]=$reset[$key]};$settings.ImportOfflineActive=$true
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
    foreach($path in @($target,$targetConfig,$receiptPath)){Assert-InstanceReplacementDirectory $path $vms}
    $tag="launcher-import-$Token-$id";$receipt=$null
    if([IO.File]::Exists($receiptPath)){
        $receipt=ConvertFrom-Json ([IO.File]::ReadAllText($receiptPath))
        if($receipt.Token -cne $Token -or $receipt.TargetId -ne $id -or $receipt.SourceId -ne $Row.SourceId -or $receipt.NativeId -lt 1){throw 'Native import creation receipt belongs to another operation.'}
    }else{
        $inventory=Assert-LauncherResetClosed;$candidates=@()
        foreach($candidate in $inventory.Keys){
            $path=Join-Path $vms "config\leidian$candidate.config";Assert-InstanceReplacementDirectory $path $vms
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
        $nativeId=[int]$candidates[0];$nativeConfig=Join-Path $vms "config\leidian$nativeId.config";Assert-InstanceReplacementDirectory $nativeConfig $vms
        $value=ConvertFrom-Json ([IO.File]::ReadAllText($nativeConfig));if($value.'statusSettings.playerName' -cne $tag){throw 'The newly registered instance does not match the import creation tag.'}
        foreach($name in @('data.vmdk','sdcard.vmdk')){$path=Join-Path $vms "leidian$nativeId\$name";Assert-InstanceReplacementDirectory $path $vms;$null=Get-TemplateDiskDescriptor $path}
        $receipt=@{Token=$Token;SourceId=$Row.SourceId;TargetId=$id;NativeId=$nativeId};Write-TemplateStageManifest $receiptPath $receipt
    }
    $nativeId=[int]$receipt.NativeId;$nativeDirectory=Join-Path $vms "leidian$nativeId";$nativeConfig=Join-Path $vms "config\leidian$nativeId.config"
    foreach($path in @($nativeDirectory,$nativeConfig)){Assert-InstanceReplacementDirectory $path $vms}
    if($nativeId -ne $id -and [IO.Directory]::Exists($nativeDirectory) -and [IO.Directory]::Exists($target)){throw 'Both native and reserved import directories exist. Neither instance was overwritten.'}
    $working=if([IO.Directory]::Exists($nativeDirectory)){$nativeDirectory}else{$target};$owner=Join-Path $working $ownerName;Assert-InstanceReplacementDirectory $owner $vms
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
        $stage=Join-Path $Settings.RestoreStateDirectory ('import-'+$journal.Token);Assert-InstanceReplacementDirectory $stage $directory;$null=[IO.Directory]::CreateDirectory($stage);Protect-DiskBackupDirectory $stage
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
                $work=Join-Path $stage "$($row.TargetId)-$($app.Package)";Assert-InstanceReplacementDirectory $work $stage
                if([IO.Directory]::Exists($work)){foreach($item in @(Get-ChildItem -LiteralPath $work -Recurse -Force)){Assert-InstanceReplacementDirectory $item.FullName $stage};[IO.Directory]::Delete($work,$true)}
                $null=[IO.Directory]::CreateDirectory($work);$entries["$($row.TargetId)/$($app.Package)"]=[LauncherImportArchive]::Prepare($app.Archive,$app.Package,$work,$StopPath)
            }finally{$lock.Dispose()}
        }}
        $sourceLocks=[Collections.Generic.List[object]]::new()
        try{
            $template=Get-LauncherResetTemplateFiles $Settings;foreach($file in $template.Files){$sourceLocks.Add([IO.File]::Open($file,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read))}
            foreach($package in $Settings.GamePackages){$reader=[LauncherOfflineDisk]::new($template.DataFile);try{$null=$reader.ImportOwners($package)}finally{$reader.Dispose()}}
            Write-LauncherImportPhase 'LDPlayer 0: preparing temporary filesystem check'
            $preflight=Join-Path $stage 'template-check.ext4';if([IO.File]::Exists($preflight)){[IO.File]::Delete($preflight)}
            $reader=[LauncherOfflineDisk]::new($template.DataFile);try{$reader.CreateEditablePartition($preflight,$StopPath)}finally{$reader.Dispose()}
            $templateRepaired=$false;Repair-LauncherImportFilesystemCopy $tools $preflight $stage $StopPath 'LDPlayer 0 preflight' ([ref]$templateRepaired)
            if(-not [IO.File]::Exists($journalPath)){Write-TemplateStageManifest $journalPath $journal}
            if(-not $journal.StateCleared){Assert-LauncherImportEmulatorsClosed $Settings;Assert-LauncherResetContinue;Write-Host 'Export and template validated. Resetting saved backups, exclusions and queues...';Clear-LauncherResetState;Set-LauncherConfigValues $Settings.ConfigFilePath @{ExcludedLdPlayerIds='0';ResetInstanceCount=[string]$plan.Plans.Count} -Automatic;$journal.StateCleared=$true;$journal.Phase='Importing';Write-TemplateStageManifest $journalPath $journal}
            $script:ResetNativeIds=@{}
            foreach($row in $journal.Plans){
                Assert-LauncherResetContinue;Assert-LauncherImportEmulatorsClosed $Settings
                $id=[int]$row.TargetId;$target=Join-Path $Settings.LdPlayerInstallPath "vms\leidian$id";$owner=Join-Path $target '.launcher-import-owner.json';Assert-InstanceReplacementDirectory $owner (Join-Path $Settings.LdPlayerInstallPath 'vms')
                $reservation=Join-Path $Settings.LdPlayerInstallPath ("vms\.launcher-import-reserved-$id.json");Assert-InstanceReplacementDirectory $reservation (Join-Path $Settings.LdPlayerInstallPath 'vms')
                if($journal.Version -ge 2 -and $row.Phase -in @('Pending','Creating')){
                    $row.Phase='Creating';Write-TemplateStageManifest $journalPath $journal
                    New-LauncherImportInstance $Settings $row $journal.Token
                    $row.Phase='Copying';Write-TemplateStageManifest $journalPath $journal
                }
                if([IO.Directory]::Exists($target)){
                    if(-not [IO.File]::Exists($owner) -and $row.Phase -eq 'Creating' -and [IO.File]::Exists($reservation)){
                        $reserved=ConvertFrom-Json ([IO.File]::ReadAllText($reservation))
                        $nativeConfig=Join-Path $Settings.LdPlayerInstallPath "vms\config\leidian$id.config";Assert-InstanceReplacementDirectory $nativeConfig (Join-Path $Settings.LdPlayerInstallPath 'vms')
                        $native=ConvertFrom-Json ([IO.File]::ReadAllText($nativeConfig))
                        if($reserved.Token -cne $journal.Token -or $reserved.SourceId -ne $row.SourceId -or $reserved.TargetId -ne $id -or $native.'statusSettings.playerName' -cne "LDPlayer-$id"){throw "The partial native instance $id does not match this import's reservation. Its files were kept."}
                        foreach($name in @('data.vmdk','sdcard.vmdk')){$nativeDisk=Join-Path $target $name;Assert-InstanceReplacementDirectory $nativeDisk (Join-Path $Settings.LdPlayerInstallPath 'vms');$null=Get-TemplateDiskDescriptor $nativeDisk}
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
                $createdReceipt=Join-Path $Settings.LdPlayerInstallPath ("vms\.launcher-import-created-$id.json");Assert-InstanceReplacementDirectory $createdReceipt (Join-Path $Settings.LdPlayerInstallPath 'vms');if([IO.File]::Exists($createdReceipt)){[IO.File]::Delete($createdReceipt)}
                Write-Host "LDPlayer $id import verified."
            }
            $inventory=Assert-LauncherResetClosed
            $expectedIds=@(@($originalIds)+@($journal.Plans.TargetId)|Sort-Object -Unique)
            if((($inventory.Keys|Sort-Object) -join ',') -cne ($expectedIds -join ',')){throw 'The final instance list differs from the existing IDs plus the reserved import IDs.'}
            $journal.Phase='Complete';Write-TemplateStageManifest (Join-Path $directory 'last-app-data-import.json') $journal
            foreach($item in @(Get-ChildItem -LiteralPath $stage -Recurse -Force)){Assert-InstanceReplacementDirectory $item.FullName $directory};[IO.Directory]::Delete($stage,$true)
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
function Repair-LauncherImportFilesystemCopy {
    param([string]$Tools,[string]$Partition,[string]$Work,[string]$StopPath,[string]$Step,[ref]$WasRepaired)
    $checker=Join-Path $Tools 'e2fsck.exe';$log=Join-Path $Work 'filesystem-check.log'
    Write-LauncherImportPhase ($Step+': checking filesystem')
    $check=Invoke-LauncherOfflineTool $checker @('-p','-f',$Partition) $Work $StopPath
    [IO.File]::AppendAllText($log,("$Step : automatic check (exit $($check.ExitCode))`r`n"+$check.Output+$check.Error+"`r`n"),[Text.UTF8Encoding]::new($false))
    if($check.ExitCode -notin @(0,1,2)){
        throw (Get-LauncherOfflineToolError $check ($Step+' could not be repaired on its temporary copy. Original LDPlayer 0 and export were not modified.'))
    }
    if($check.ExitCode){Write-Host ($Step+': repaired the temporary filesystem copy; verifying it before continuing.')}
    $verify=Invoke-LauncherOfflineTool $checker @('-n','-f',$Partition) $Work $StopPath
    [IO.File]::AppendAllText($log,("$Step : read-only verification (exit $($verify.ExitCode))`r`n"+$verify.Output+$verify.Error+"`r`n"),[Text.UTF8Encoding]::new($false))
    $uncorrected=($verify.Output+$verify.Error) -match '(?im)(?:\?\s*no\s*$|WARNING:\s*Filesystem still has errors|UNEXPECTED INCONSISTENCY|unsupported (?:feature|filesystem))'
    if($verify.ExitCode -ne 0 -or $uncorrected){throw (Get-LauncherOfflineToolError $verify ($Step+' did not pass verification after temporary-copy repair. Original LDPlayer 0 and export were not modified.'))}
    if($WasRepaired){$WasRepaired.Value=[bool]($check.ExitCode -ne 0 -or ($check.Output+$check.Error) -match '(?i)recovering journal|filesystem was modified|file system was modified')}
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
function Initialize-LauncherAppExportNative {
    if('LauncherAppExportResult' -as [type]){return}
    throw 'The app-data exporter is unavailable. Reopen the updated launcher.'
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
    Assert-InstanceReplacementDirectory $full $Root
    if($Keep -and $full -ieq [IO.Path]::GetFullPath($Keep)){return}
    if([IO.Directory]::Exists($full)){
        foreach($child in @(Get-ChildItem -LiteralPath $full -Force)){Remove-LauncherQueueItem $child.FullName $Root $Keep}
        if(-not $Keep -or -not ([IO.Path]::GetFullPath($Keep)).StartsWith($full.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)){[IO.Directory]::Delete($full,$false)}
    }elseif([IO.File]::Exists($full)){[IO.File]::Delete($full)}
}
function Invoke-DataReplacement {
    Assert-PoolSetupTurn
    if(-not (Test-LauncherServerGroupId $Config $InstanceIndex)){throw 'This emulator is outside the selected server-link group.'}
    $id=[int]$InstanceIndex
    if($id -le 0){throw 'Template 0 cannot be changed by automatic data recovery.'}
    Enter-EmulatorLoadingSlot
    $path=Get-DataReplacementPath;$state=[IO.Path]::GetDirectoryName($path)
    $null=[IO.Directory]::CreateDirectory($state)
    $mutex=New-Object Threading.Mutex $false,($Config.RestoreMutexName+'-Instance-'+$id);$held=$false;$journal=$null;$completionWritten=$false
    try{
        while(-not $held){
            if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before data replacement.')}
            try{$held=$mutex.WaitOne(1000)}catch [Threading.AbandonedMutexException]{$held=$true}
        }
        Enter-EmulatorRestoreSlot
        $script:RestoreQueueRecord.Phase='Restoring';Write-RestoreQueueRecord $script:RestoreQueuePath $script:RestoreQueueRecord
        $script:ReplacementFileTransaction=$true
        $journal=Read-PendingDataReplacement
        if(-not $journal -and $script:ActiveDataReplacementToken -and [IO.File]::Exists($path)){
            $completed=ConvertFrom-Json ([IO.File]::ReadAllText($path))
            if($completed.Phase -eq 'Completed' -and $completed.Token -ceq $script:ActiveDataReplacementToken){Reset-DataReplacementRuntime;return}
        }
        if(-not $journal){
            $journal=[pscustomobject]@{Version=1;Kind='DataReplacement';Id=$id;Token=[guid]::NewGuid().ToString('N');Phase='Closing';Reason=[string]$script:PendingRecoveryReason;CreatedUtc=[datetime]::UtcNow.ToString('o')}
            Write-TemplateStageManifest $path $journal
        }
        $script:ActiveDataReplacementToken=$journal.Token
        Set-EmulatorLiveObservation -EmulatorState DataReplacing -ResetApps
        Write-FlowStatus "Data replacement: restoring LDPlayer $id data and SD disks from its backup." -Key DataRecovery -Emulator
        Wait-InstanceReplacementSourcesClosed -OldId $id -Settings $Config -Journal $journal -JournalPath $path
        Assert-DataReplacementClosed $Config $id $journal
        $backup=Get-DiskBackupEntry $Config $id
        if(-not $backup){throw 'This emulator has no complete backup. Data replacement will retry; the current disk was kept.'}
        $source=Join-Path $backup.Directory 'data.vmdk';$record=$backup.Manifest.Files.'data.vmdk'
        Assert-InstanceReplacementDirectory $source (Get-DiskBackupRoot $Config)
        $registration=Get-DataReplacementRegistration $Config $id
        $target=$registration.Target;$stage=$target+'.recovery-'+$journal.Token+'.tmp'
        Assert-InstanceReplacementDirectory $stage (Join-Path $Config.LdPlayerInstallPath 'vms')
        if([IO.File]::Exists($target)){$exclusive=[IO.File]::Open($target,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None);$exclusive.Dispose()}
        if($journal.SourceHash -and ($journal.SourceHash -ine $record.Sha256 -or $journal.Length -ne $record.Length -or $journal.TargetUuid -ine $registration.Uuid -or $journal.VmHash -ine $registration.VmHash)){throw 'The backup or VM registration changed during data recovery. Files were kept for inspection.'}
        if(-not $journal.SourceHash){
            foreach($field in @{SourceHash=$record.Sha256;Length=[long]$record.Length;TargetUuid=$registration.Uuid;VmHash=$registration.VmHash}.GetEnumerator()){$journal|Add-Member NoteProperty $field.Key $field.Value -Force}
            $journal.Phase='Copying';Write-TemplateStageManifest $path $journal
        }
        Prepare-DataReplacementSd $Config $backup $journal $path
        $installed=$false
        if($journal.InstalledHash -and $journal.Phase -eq 'Installing'){$installed=Test-DataReplacementDisk $target $journal.Length $journal.InstalledHash $journal.TargetUuid}
        if(-not $installed){
            $prepared=$false
            if($journal.InstalledHash){try{$prepared=Test-DataReplacementDisk $stage $journal.Length $journal.InstalledHash $journal.TargetUuid}catch{$prepared=$false}}
            if(-not $prepared){
                $journal.Phase='Copying';Write-TemplateStageManifest $path $journal
                Write-FlowStatus 'Verifying and staging the saved data disk...' -Key DataRecovery -Emulator
                Initialize-OfflineDiskNative
                $hash=[LauncherOfflineSession]::CopyVerified($source,$stage,[string]$Config.StopFilePath,$false)
                if($hash -ine $journal.SourceHash -or (Get-FileHash -LiteralPath $stage).Hash -ine $journal.SourceHash){throw 'The saved data disk failed verification. The current disk was kept.'}
                $null=Get-TemplateDiskDescriptor $stage
                Set-TemplateDiskHostUuid $stage $journal.TargetUuid
                $journal|Add-Member NoteProperty InstalledHash (Get-FileHash -LiteralPath $stage).Hash -Force
                if(-not (Test-DataReplacementDisk $stage $journal.Length $journal.InstalledHash $journal.TargetUuid)){throw 'The prepared data disk failed verification. The current disk was kept.'}
            }
            if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before replacing the data disk.')}
            Assert-DataReplacementClosed $Config $id $journal
            $now=Get-DataReplacementRegistration $Config $id
            if($now.VmHash -ine $journal.VmHash -or $now.Uuid -ine $journal.TargetUuid){throw 'VM registration changed before installation. The current disk was kept.'}
            $journal.Phase='Installing';Write-TemplateStageManifest $path $journal
            Write-FlowStatus 'Installing the verified data disk...' -Key DataRecovery -Emulator
            if([IO.File]::Exists($target)){[IO.File]::Replace($stage,$target,[NullString]::Value)}else{[IO.File]::Move($stage,$target)}
        }
        Assert-DataReplacementClosed $Config $id $journal
        if(-not (Test-DataReplacementDisk $target $journal.Length $journal.InstalledHash $journal.TargetUuid)){throw 'Installed data verification did not pass. Recovery remains pending.'}
        $exclusive=[IO.File]::Open($target,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::None);$exclusive.Dispose()
        if([IO.File]::Exists($stage)){[IO.File]::Delete($stage)}
        Install-DataReplacementSd $Config $journal $path
        $journal.Phase='Completed';$journal|Add-Member NoteProperty CompletedUtc ([datetime]::UtcNow.ToString('o')) -Force
        Write-TemplateStageManifest $path $journal
        $completionWritten=$true
        Reset-DataReplacementRuntime
        Write-FlowStatus 'Data and SD replacement verified. Continuing normal startup.' -Key DataRecovery -Emulator
    }catch{
        if($journal){try{if($journal.Phase -eq 'Completed' -and -not $completionWritten){$journal.Phase='Installing'};$journal|Add-Member NoteProperty LastError $_.Exception.Message -Force;Write-TemplateStageManifest $path $journal}catch{}}
        throw
    }finally{
        $script:ReplacementFileTransaction=$false;Exit-EmulatorRestoreSlot
        if($held){$mutex.ReleaseMutex()};$mutex.Dispose()
    }
}
function Get-ReplacementCleanupVmText {
    param($Settings,$Journal)
    if(-not $Journal.PreparedVmText){throw 'The saved VM metadata is unavailable for native cleanup. Remaining old files were kept.'}
    $xml=[xml]::new();$xml.XmlResolver=$null;$xml.PreserveWhitespace=$true;$xml.LoadXml([string]$Journal.PreparedVmText)
    $machine=$xml.SelectSingleNode('//*[local-name()="Machine"]')
    if(-not $machine -or $machine.name -cne "leidian$($Journal.NewId)"){throw 'Saved VM metadata does not match the verified replacement. Old files were kept.'}
    $machine.SetAttribute('name',"leidian$($Journal.OldId)")
    $machine.SetAttribute('uuid',('{'+(Get-TemplateTargetUuid $machine.uuid.Trim('{}') $Journal.NewId $Journal.OldId)+'}'))
    $changes=@{}
    foreach($disk in @($xml.SelectNodes('//*[local-name()="HardDisk"]'))){
        if($disk.type -ceq 'Readonly' -and [IO.Path]::IsPathRooted([string]$disk.location) -and [IO.Path]::GetFullPath([string]$disk.location) -ieq (Join-Path $Settings.LdPlayerInstallPath 'system.vmdk')){continue}
        if($disk.type -cne 'Normal' -or $disk.location -cne 'data.vmdk'){throw 'Saved VM metadata references an unsupported disk. Native cleanup was postponed.'}
        $previous=$disk.uuid.Trim('{}');$changes[$previous]=Get-TemplateTargetUuid $previous $Journal.NewId $Journal.OldId
        $disk.SetAttribute('uuid',('{'+$changes[$previous]+'}'))
    }
    if(-not $changes.Count){throw 'Saved VM metadata has no supported private data disk. Native cleanup was postponed.'}
    foreach($image in @($xml.SelectNodes('//*[local-name()="Image"]'))){$key=$image.uuid.Trim('{}');if($changes.ContainsKey($key)){$image.SetAttribute('uuid',('{'+$changes[$key]+'}'))}}
    return $xml.OuterXml
}
function Install-DataReplacementSd {
    param($Settings,$Journal,[string]$JournalPath)
    $id=[int]$Journal.Id;$vms=Join-Path $Settings.LdPlayerInstallPath 'vms'
    $target=Join-Path $vms "leidian$id\sdcard.vmdk";$stage=$target+'.recovery-'+$Journal.Token+'.tmp';$sd=$Journal.Sd
    foreach($file in @($target,$stage)){Assert-InstanceReplacementDirectory $file $vms}
    Assert-DataReplacementClosed $Settings $id $Journal
    if(-not ($sd.InstallStarted -and (Test-DataReplacementDisk $target $sd.Length $sd.InstalledHash $sd.TargetUuid))){
        if(-not (Test-DataReplacementDisk $stage $sd.Length $sd.InstalledHash $sd.TargetUuid)){throw 'The verified SD staging disk is unavailable. Recovery remains pending.'}
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before installing the SD disk.')}
        $sd.InstallStarted=$true;Write-TemplateStageManifest $JournalPath $Journal
        Write-FlowStatus 'Installing the verified SD disk...' -Key DataRecoverySd -Emulator
        if([IO.File]::Exists($target)){[IO.File]::Replace($stage,$target,[NullString]::Value)}else{[IO.File]::Move($stage,$target)}
    }
    if(-not (Test-DataReplacementDisk $target $sd.Length $sd.InstalledHash $sd.TargetUuid)){throw 'Installed SD verification did not pass. Recovery remains pending.'}
    $lock=[IO.File]::Open($target,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::None);$lock.Dispose()
    if([IO.File]::Exists($stage)){[IO.File]::Delete($stage)}
}
function Prepare-DataReplacementSd {
    param($Settings,$Backup,$Journal,[string]$JournalPath)
    $id=[int]$Journal.Id;$vms=Join-Path $Settings.LdPlayerInstallPath 'vms'
    $source=Join-Path $Backup.Directory 'sdcard.vmdk';$record=$Backup.Manifest.Files.'sdcard.vmdk'
    $target=Join-Path $vms "leidian$id\sdcard.vmdk";$stage=$target+'.recovery-'+$Journal.Token+'.tmp'
    Assert-InstanceReplacementDirectory $source (Get-DiskBackupRoot $Settings)
    foreach($file in @($target,$stage)){Assert-InstanceReplacementDirectory $file $vms}
    if(-not $Journal.Sd){
        $uuid=Get-TemplateTargetUuid (Get-TemplateDiskDescriptor $source).Uuid ([int]$Backup.Manifest.SourceId) $id
        try{if([IO.File]::Exists($target)){$existing=(Get-TemplateDiskDescriptor $target).Uuid;if($existing){$uuid=$existing}}}catch{}
        $Journal|Add-Member NoteProperty Sd ([pscustomobject]@{SourceHash=$record.Sha256;Length=[long]$record.Length;TargetUuid=$uuid;InstalledHash='';InstallStarted=$false}) -Force
        Write-TemplateStageManifest $JournalPath $Journal
    }
    $sd=$Journal.Sd
    if($sd.SourceHash -ine $record.Sha256 -or $sd.Length -ne $record.Length -or $sd.TargetUuid -notmatch '^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$'){throw 'The saved SD disk changed during recovery. Recovery remains pending.'}
    if([IO.File]::Exists($target)){$lock=[IO.File]::Open($target,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None);$lock.Dispose()}
    if($sd.InstallStarted -and $sd.InstalledHash -and (Test-DataReplacementDisk $target $sd.Length $sd.InstalledHash $sd.TargetUuid)){return}
    if($sd.InstalledHash -and (Test-DataReplacementDisk $stage $sd.Length $sd.InstalledHash $sd.TargetUuid)){return}
    Write-FlowStatus 'Verifying and staging the saved SD disk...' -Key DataRecoverySd -Emulator
    Initialize-OfflineDiskNative
    $hash=[LauncherOfflineSession]::CopyVerified($source,$stage,[string]$Settings.StopFilePath,$false)
    if($hash -ine $sd.SourceHash -or (Get-FileHash -LiteralPath $stage).Hash -ine $sd.SourceHash){throw 'The saved SD disk failed verification. Recovery remains pending.'}
    Set-TemplateDiskHostUuid $stage $sd.TargetUuid
    $sd.InstalledHash=(Get-FileHash -LiteralPath $stage).Hash
    if(-not (Test-DataReplacementDisk $stage $sd.Length $sd.InstalledHash $sd.TargetUuid)){throw 'The staged SD disk failed verification. Recovery remains pending.'}
    Write-TemplateStageManifest $JournalPath $Journal
}
function Assert-ReplacementCleanupTarget {
    param($Settings,$Journal)
    $successor=Get-InstanceReplacementSuccessor $Settings $Journal
    $current=$Journal
    if($successor.Superseded){
        $previous=[int]$successor.Chain[-2]
        $path=Join-Path (Get-InstanceReplacementPaths $Settings).State "replacement-$previous.json"
        Assert-InstanceReplacementDirectory $path (Get-InstanceReplacementPaths $Settings).State
        if(-not [IO.File]::Exists($path)){throw 'The latest replacement journal is unavailable. Old files were kept.'}
        $current=ConvertFrom-Json ([IO.File]::ReadAllText($path))
        if($current.Kind -cne 'InstanceReplacement' -or $current.OldId -ne $previous -or $current.NewId -ne $successor.CurrentId -or $current.Token -notmatch '^[a-f0-9]{32}$' -or $current.Phase -notin @('Installed','Ready','Completed')){throw 'The latest replacement journal does not match its chain. Old files were kept.'}
    }
    Assert-InstalledInstanceReplacement $Settings $current -AllowRunning
}
function Get-EmulatorPoolMonitorCandidates {
    param($Records,[datetime]$Now=[datetime]::UtcNow)
    $eligible=@($Records|Where-Object{-not $_.BusyRole -and $_.Status -ne 'NeedsSetup' -and $_.NextCheckAt -le $Now}|Sort-Object {[int]$_.Id})
    $replacements=@($eligible|Where-Object{Test-EmulatorPoolReplacementQueued $_})
    if($replacements.Count){return $replacements}
    return $eligible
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
function Get-DataReplacementPath {
    param($Settings=$Config,[int]$Id=$InstanceIndex)
    $paths=Get-InstanceReplacementPaths $Settings
    if(-not $paths){return ''}
    return (Join-Path $paths.State "data-replacement-$Id.json")
}
function Test-DataReplacementDisk {
    param([string]$Path,[long]$Length,[string]$Hash,[string]$Uuid)
    if(-not [IO.File]::Exists($Path)){return $false}
    $item=Get-Item -LiteralPath $Path
    if($item.Length -ne $Length){return $false}
    try{if((Get-TemplateDiskDescriptor $Path).Uuid -ine $Uuid){return $false}}catch{return $false}
    return (Get-FileHash -LiteralPath $Path).Hash -ieq $Hash
}
function Get-DataReplacementRegistration {
    param($Settings,[int]$Id)
    $vms=Join-Path $Settings.LdPlayerInstallPath 'vms';$root=Join-Path $vms "leidian$Id"
    $path=Join-Path $root 'leidian.vbox';$target=Join-Path $root 'data.vmdk'
    Assert-InstanceReplacementDirectory $path $vms
    Assert-InstanceReplacementDirectory $target $vms
    $xml=[xml]::new();$xml.XmlResolver=$null;$xml.Load($path)
    $machine=$xml.SelectSingleNode('//*[local-name()="Machine"]')
    if(-not $machine -or $machine.name -cne "leidian$Id"){throw 'The affected emulator VM registration does not match its ID. Its data disk was kept.'}
    $disks=@($machine.SelectNodes('.//*[local-name()="HardDisk"]')|Where-Object{[IO.Path]::GetFileName([string]$_.location) -ieq 'data.vmdk'})
    if($disks.Count -ne 1){throw 'The affected emulator needs exactly one registered data disk. Its files were kept.'}
    $location=[string]$disks[0].location
    $resolved=if([IO.Path]::IsPathRooted($location)){[IO.Path]::GetFullPath($location)}else{[IO.Path]::GetFullPath((Join-Path $root $location))}
    $uuid=([string]$disks[0].uuid).Trim('{}')
    if($resolved -ine [IO.Path]::GetFullPath($target) -or $uuid -notmatch '^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$'){throw 'The registered data disk path or UUID is invalid. Its files were kept.'}
    return @{Target=$target;Uuid=$uuid;VmHash=(Get-FileHash -LiteralPath $path).Hash}
}
function Assert-ReplacementDeleteSourceStopped {
    param($Settings,$Journal)
    $id=[int]$Journal.OldId;$inventory=Get-BootInventory $Settings
    if(-not $inventory -or $inventory.Count -eq 0){throw 'Old-instance deletion is waiting for a usable emulator list.'}
    if($inventory.ContainsKey($id)){
        $row=$inventory[$id]
        if($row.ProcessId -gt 0 -or $row.AndroidStarted -or $row.UiProcessId -gt 0 -or $row.VmProcessId -gt 0){throw "LDPlayer $id has not fully stopped. Native deletion will retry."}
    }
    $remaining=@(Get-ReplacementSourceHostProcesses $Settings $id @($Journal.SourceHostProcesses) $inventory)
    if($remaining.Count){
        foreach($record in $remaining){Stop-ReplacementSourceHostProcess $Settings $id $record}
        $remaining=@(Get-ReplacementSourceHostProcesses $Settings $id $remaining)
        if($remaining.Count){throw "LDPlayer $id still has background processes. Native deletion will retry."}
    }
    $vms=Join-Path $Settings.LdPlayerInstallPath 'vms';$root=Join-Path $vms "leidian$id"
    foreach($name in @('data.vmdk','sdcard.vmdk','leidian.vbox','leidian.vbox-prev')){
        $path=Join-Path $root $name;Assert-InstanceReplacementDirectory $path $vms
        if([IO.File]::Exists($path)){
            try{$lock=[IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None);$lock.Dispose()}
            catch{throw "LDPlayer $id file $name is still locked. Native deletion will retry after it is released."}
        }
    }
    return $inventory
}
function Invoke-AdbInstanceReplacement {
    param([switch]$FreshData)
    $oldId=[int]$InstanceIndex
    if($oldId -le 0){throw 'Template 0 cannot be replaced by package-check recovery.'}
    $paths=Get-InstanceReplacementPaths $Config
    $null=[IO.Directory]::CreateDirectory($paths.State)
    $journalPath=Join-Path $paths.State "replacement-$oldId.json"
    Enter-EmulatorLoadingSlot
    $mutex=New-Object Threading.Mutex $false,($Config.RestoreMutexName+'-NewInstance');$held=$false
    $instanceMutex=New-Object Threading.Mutex $false,($Config.RestoreMutexName+'-Instance-'+$oldId);$instanceHeld=$false
    $journal=$null
    try{
        while(-not $instanceHeld){
            Assert-PoolSetupTurn
            try{$instanceHeld=$instanceMutex.WaitOne(1000)}catch [Threading.AbandonedMutexException]{$instanceHeld=$true}
        }
        Enter-EmulatorRestoreSlot
        Set-EmulatorLiveObservation -EmulatorState Replacing
        $script:RestoreQueueRecord.Phase='Restoring';Write-RestoreQueueRecord $script:RestoreQueuePath $script:RestoreQueueRecord

        while(-not $held){
            if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while waiting for instance replacement.')}
            try{$held=$mutex.WaitOne(1000)}catch [Threading.AbandonedMutexException]{$held=$true}
        }
        $script:ReplacementFileTransaction=$true
        $journal=$null
        if([IO.File]::Exists($journalPath)){$journal=ConvertFrom-Json ([IO.File]::ReadAllText($journalPath))}
        
        
        
        if($journal -and -not (Test-InstanceReplacementPending $journal) -and $script:ActiveInstanceReplacementToken -cne $journal.Token){$journal=$null}
        if(-not $journal){
            $newId=Get-NextInstanceReplacementId $Config;$token=[guid]::NewGuid().ToString('N')
            $dataSource='DiskBackup'
            $journal=[pscustomobject]@{Version=2;Kind='InstanceReplacement';RecoveryKind='AdbConnection';OldId=$oldId;NewId=$newId;Token=$token;Phase='Preparing';TransferMode='CopyDelete';DataSource=$dataSource;Stage=(Join-Path $Config.LdPlayerInstallPath "vms\.joiner-replacement-$newId-$token");DataUuid='';SdUuid=''}
            Write-TemplateStageManifest $journalPath $journal
        }
        if($journal.OldId -ne $oldId -or $journal.Kind -cne 'InstanceReplacement' -or $journal.NewId -le $oldId -or $journal.Token -notmatch '^[a-f0-9]{32}$' -or $journal.Phase -notin @('Preparing','Copying','Moving','Prepared','Installing','Installed','Ready','Completed')){throw 'Replacement journal does not match the affected instance.'}
        if($journal.Phase -eq 'Ready' -and $journal.DeferredSourceCleanup){$journal.Phase='Installed';Write-TemplateStageManifest $journalPath $journal}
        $expectedStage=Join-Path $Config.LdPlayerInstallPath "vms\.joiner-replacement-$($journal.NewId)-$($journal.Token)"
        if([IO.Path]::GetFullPath($journal.Stage) -ine [IO.Path]::GetFullPath($expectedStage)){throw 'Replacement staging path does not match its journal.'}
        $successor=Get-InstanceReplacementSuccessor $Config $journal
        if($successor.Superseded){
            Wait-InstanceReplacementSourcesClosed -OldId $oldId -Settings $Config -Journal $journal -JournalPath $journalPath
            Complete-SupersededInstanceReplacement $Config $journal $journalPath $successor
            $signal=[OperationCanceledException]::new('An older replacement was finalized; its obsolete worker is retired.')
            $signal.Data['InstanceReplacementRetired']=$true;throw $signal
        }
        Resolve-InstanceReplacementIdConflict $Config $journal $journalPath
        if($Config.LdPlayerIds -contains [int]$journal.NewId){throw 'The replacement ID is already assigned in this run. Existing instances were left unchanged.'}
        $script:ActiveInstanceReplacementToken=[string]$journal.Token
        
        
        if($journal.Phase -notin @('Ready','Completed')){$mutex.ReleaseMutex();$held=$false}
        if($journal.Phase -notin @('Ready','Completed')){
            $closeStep=if($journal.Phase -eq 'Preparing'){'Confirming the affected emulator is closed'}else{'Resuming saved '+$journal.Phase.ToLowerInvariant()+' progress'}
            Set-InstanceReplacementStep $journal $journalPath $closeStep
            Wait-InstanceReplacementSourcesClosed -OldId $oldId -Settings $Config -Journal $journal -JournalPath $journalPath
        }
        
        
        if($journal.Phase -in @('Preparing','Prepared','Installing') -and ($journal.SourceKind -cne 'AffectedInstance' -or $journal.TransferMode -notin @('Move','CopyDelete')) -and -not [IO.Directory]::Exists((Join-Path $Config.LdPlayerInstallPath "vms\leidian$($journal.NewId)"))){
            $journal.Phase='Preparing';Write-TemplateStageManifest $journalPath $journal
        }
        if($journal.Phase -eq 'Preparing'){
            if([IO.Directory]::Exists($journal.Stage)){
                $expected=Join-Path $Config.LdPlayerInstallPath "vms\.joiner-replacement-$($journal.NewId)-$($journal.Token)"
                if([IO.Path]::GetFullPath($journal.Stage) -ine [IO.Path]::GetFullPath($expected)){throw 'Partial staging path does not match its journal.'}
                Assert-InstanceReplacementDirectory $journal.Stage (Join-Path $Config.LdPlayerInstallPath 'vms')
                [IO.Directory]::Delete($journal.Stage,$true)
            }
            
            $journal|Add-Member NoteProperty TransferMode 'CopyDelete' -Force
            Write-FlowStatus "Creating LDPlayer $($journal.NewId): copying and verifying the replacement files before deleting closed instance $oldId. Data source: $($journal.DataSource)."
        }
        if($journal.Phase -in @('Preparing','Moving','Copying')){
            Set-InstanceReplacementStep $journal $journalPath 'Copying replacement files'
            Prepare-InstanceReplacementFiles $Config $journal $journalPath
        }
        if($journal.Phase -in @('Prepared','Installing')){
            Set-InstanceReplacementStep $journal $journalPath 'Installing replacement files'
            if($journal.TransferMode -in @('Move','CopyDelete')){Assert-MovedInstanceSourceClosed $Config $oldId}
            elseif((Get-RestoreTargetInfo -Id $oldId).Running){throw 'The source restarted during preparation. Installation was postponed.'}
            Install-InstanceReplacementFiles $Config $journal $journalPath
        }
        if($journal.Phase -eq 'Installed'){
            while(-not $held){
                if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before replacement metadata.')}
                try{$held=$mutex.WaitOne(1000)}catch [Threading.AbandonedMutexException]{$held=$true}
            }
            $target=Get-RestoreTargetInfo -Id $journal.NewId
            Set-InstanceReplacementStep $journal $journalPath 'Verifying replacement'
            if($target.Name -cne "LDPlayer-$($journal.NewId)"){throw 'The replacement name does not match the journal.'}
            try{Assert-InstalledInstanceReplacement $Config $journal -AllowRunning}
            catch{
                if($target.Running){throw}
                $journal.Phase='Installing';Write-TemplateStageManifest $journalPath $journal
                Install-InstanceReplacementFiles $Config $journal $journalPath
            }
            Complete-InstanceReplacementMetadata $Config $journal $journalPath
        }
        if($journal.Phase -notin @('Ready','Completed')){throw 'The replacement transaction is incomplete.'}
        if($journal.Phase -eq 'Ready'){
            Wait-InstanceReplacementSourcesClosed -OldId $oldId -Settings $Config -Journal $journal -JournalPath $journalPath
            Assert-InstalledInstanceReplacement $Config $journal -AllowRunning
            $oldRoot=Join-Path $Config.LdPlayerInstallPath "vms\leidian$oldId";$oldConfig=Join-Path $Config.LdPlayerInstallPath "vms\config\leidian$oldId.config"
            if([IO.Directory]::Exists($oldRoot) -or [IO.File]::Exists($oldConfig)){$journal.Phase='Installed';Write-TemplateStageManifest $journalPath $journal;throw 'Old files remain. Cleanup will resume before handoff.'}
        }
        if([IO.Directory]::Exists($journal.Stage)){
            Set-InstanceReplacementStep $journal $journalPath 'Removing completed staging files'
            Assert-InstanceReplacementDirectory $journal.Stage (Join-Path $Config.LdPlayerInstallPath 'vms')
            foreach($item in @(Get-ChildItem -LiteralPath $journal.Stage -Force -Recurse)){Assert-InstanceReplacementDirectory $item.FullName (Join-Path $Config.LdPlayerInstallPath 'vms')}
            [IO.Directory]::Delete($journal.Stage,$true)
        }
        Set-InstanceReplacementStep $journal $journalPath 'Transferring worker to the new ID'
        $event=@{OldId=$oldId;NewId=[int]$journal.NewId;Token=$journal.Token}
        Write-TemplateStageManifest (Join-Path $Config.ReplacementHandoffDirectory "handoff-$oldId.json") $event
    }catch{
        if($journal -and $instanceHeld -and -not $_.Exception.Data['InstanceReplacementRetired']){
            try{
                $journal|Add-Member NoteProperty LastError ([string]$_.Exception.Message) -Force
                $journal|Add-Member NoteProperty RetryCount (1+[int]$journal.RetryCount) -Force
                Write-TemplateStageManifest $journalPath $journal
            }catch{}
        }
        throw
    }finally{
        $script:ReplacementFileTransaction=$false;Exit-EmulatorRestoreSlot
        if($held){$mutex.ReleaseMutex()};$mutex.Dispose()
        if($instanceHeld){$instanceMutex.ReleaseMutex()};$instanceMutex.Dispose()
    }
    Write-FlowStatus "Replacement $($journal.NewId) is ready. Transferring its worker..."
    $ackPath=Join-Path $Config.ReplacementHandoffDirectory "ack-$oldId.json"
    while($true){
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped after replacement registration.')}
        
        
        $durable=ConvertFrom-Json ([IO.File]::ReadAllText($journalPath))
        if($durable.Phase -eq 'Completed' -and $durable.Token -ceq $journal.Token -and $durable.HandoffSession -ceq $Config.ReplacementHandoffDirectory){
            $signal=[OperationCanceledException]::new('The instance was replaced; switching this worker to the new ID.')
            $signal.Data['InstanceReplacementId']=[int]$journal.NewId;$signal.Data['ReplacementBoot']=$durable.HandoffBoot
            throw $signal
        }
        if([IO.File]::Exists($ackPath)){
            $ack=ConvertFrom-Json ([IO.File]::ReadAllText($ackPath))
            if($ack.Token -ceq $journal.Token -and $ack.NewId -eq $journal.NewId){
                $signal=[OperationCanceledException]::new('The instance was replaced; switching this worker to the new ID.')
                $signal.Data['InstanceReplacementId']=[int]$journal.NewId;$signal.Data['ReplacementBoot']=$ack.Boot
                throw $signal
            }
        }
        Start-Sleep -Seconds 1
    }
}
function Assert-DataReplacementClosed {
    param($Settings,[int]$Id,$Journal)
    $inventory=Get-BootInventory $Settings
    if(-not $inventory -or -not $inventory.ContainsKey($Id)){throw 'Data replacement is waiting for a usable inventory containing the affected emulator.'}
    $row=$inventory[$Id]
    if($row.ProcessId -gt 0 -or $row.AndroidStarted -or $row.UiProcessId -gt 0 -or $row.VmProcessId -gt 0){throw 'The affected emulator is still running. Its data disk was kept.'}
    if(@(Get-ReplacementSourceHostProcesses $Settings $Id @($Journal.SourceHostProcesses) $inventory).Count){throw 'The affected emulator still has background processes. Data replacement will retry after they exit.'}
}
function Test-EmulatorPoolReplacementQueued {
    param($Record)
    return ($Record.StartupReplacementPriority -or ($Record.State -and ($Record.State.PendingInstanceReplacement -or $Record.State.PendingEmulatorRestore)))
}
function Restore-ReplacementCleanupRegistration {
    param($Settings,$Journal,[string]$JournalPath)
    $id=[int]$Journal.OldId;$vms=Join-Path $Settings.LdPlayerInstallPath 'vms'
    $old=Join-Path $vms "leidian$id";$path=Join-Path $vms "config\leidian$id.config"
    foreach($item in @($old,$path)){Assert-InstanceReplacementDirectory $item $vms}
    $inventory=Assert-ReplacementDeleteSourceStopped $Settings $Journal
    if($inventory.ContainsKey($id)){return}
    $vm=Join-Path $old 'leidian.vbox';Assert-InstanceReplacementDirectory $vm $vms
    $vmText=$null
    if(-not [IO.Directory]::Exists($old) -or -not [IO.File]::Exists($vm)){$vmText=Get-ReplacementCleanupVmText $Settings $Journal}
    $Journal|Add-Member NoteProperty SourceCleanupRegistrationPending $true -Force
    Write-TemplateStageManifest $JournalPath $Journal
    if(-not [IO.Directory]::Exists($old)){
        $stage=Join-Path $vms ('.launcher-cleanup-'+$id+'-'+$Journal.Token)
        $owner=Join-Path $stage 'owner.json'
        foreach($item in @($stage,$owner)){Assert-InstanceReplacementDirectory $item $vms}
        if([IO.Directory]::Exists($stage)){
            if(-not [IO.File]::Exists($owner) -and [IO.Directory]::GetFileSystemEntries($stage).Length -eq 0){Write-TemplateStageManifest $owner @{OldId=$id;Token=$Journal.Token}}
            $receipt=ConvertFrom-Json ([IO.File]::ReadAllText($owner))
            if($receipt.Token -cne $Journal.Token -or $receipt.OldId -ne $id){throw 'The old-ID cleanup metadata folder belongs to another operation.'}
        }else{
            $null=[IO.Directory]::CreateDirectory($stage)
            Write-TemplateStageManifest $owner @{OldId=$id;Token=$Journal.Token}
        }
        $null=Assert-ReplacementDeleteSourceStopped $Settings $Journal
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before recreating the old-ID cleanup folder.')}
        [IO.Directory]::Move($stage,$old)
        $Journal|Add-Member NoteProperty SourceCleanupDirectoryRecreated $true -Force
        Write-TemplateStageManifest $JournalPath $Journal
    }
    if(-not [IO.File]::Exists($vm)){Write-ReplacementCleanupMetadata $vm $vmText $vms $Journal.Token}
    if(-not [IO.File]::Exists($path)){
        if(-not $Journal.PreparedConfigText){throw "LDPlayer $id is unregistered. Its saved config is unavailable for native removal; files were kept."}
        $configuration=ConvertFrom-Json ([string]$Journal.PreparedConfigText)
        if(-not $configuration -or $configuration.'statusSettings.playerName' -cne "LDPlayer-$($Journal.NewId)"){throw 'The saved replacement config does not match this transaction. Old files were kept.'}
        $configuration|Add-Member NoteProperty 'statusSettings.playerName' "LDPlayer-$id" -Force
        $configuration|Add-Member NoteProperty 'basicSettings.autoRun' $false -Force
        $configuration|Add-Member NoteProperty 'basicSettings.rootMode' $false -Force
        $text=($configuration|ConvertTo-Json -Depth 30) -replace ('(?i)leidian'+[regex]::Escape([string]$Journal.NewId)+'(?=[\\/."\s]|$)'),('leidian'+$id)
        $Journal|Add-Member NoteProperty SourceCleanupRegistrationText $text -Force
        $Journal|Add-Member NoteProperty SourceCleanupRegistrationPending $true -Force
        Write-TemplateStageManifest $JournalPath $Journal
        $null=Assert-ReplacementDeleteSourceStopped $Settings $Journal
        Write-ReplacementCleanupMetadata $path $text $vms $Journal.Token
    }
    $deadline=[datetime]::UtcNow.AddSeconds(3)
    do{
        $inventory=Assert-ReplacementDeleteSourceStopped $Settings $Journal
        if($inventory.ContainsKey($id)){break}
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while waiting for the old-ID cleanup registration.')}
        Start-Sleep -Milliseconds 500
    }while([datetime]::UtcNow -lt $deadline)
    if(-not $inventory.ContainsKey($id)){throw "LDPlayer $id still is not registered for native removal. Its files were kept; cleanup will retry."}
    Write-FlowStatus "Old ID $id metadata is ready for LDPlayer's built-in removal. No disks were copied or emulator opened." -Key CleanupRegistration -Emulator
    $Journal|Add-Member NoteProperty SourceCleanupRegistrationPending $false -Force
    Write-TemplateStageManifest $JournalPath $Journal
}
function Read-PendingDataReplacement {
    param($Settings=$Config,[int]$Id=$InstanceIndex)
    if(-not (Test-LauncherServerGroupId $Settings $Id)){return $null}
    $path=Get-DataReplacementPath $Settings $Id
    if(-not $path -or -not [IO.File]::Exists($path)){return $null}
    Assert-InstanceReplacementDirectory $path (Get-InstanceReplacementPaths $Settings).State
    $entry=ConvertFrom-Json ([IO.File]::ReadAllText($path))
    if($entry.Version -ne 1 -or $entry.Kind -cne 'DataReplacement' -or $entry.Id -ne $Id -or $Id -le 0 -or $entry.Token -notmatch '^[a-f0-9]{32}$' -or $entry.Phase -notin @('Closing','Copying','Installing','Completed')){throw 'The data-replacement journal is invalid. Emulator files were kept.'}
    if($entry.Phase -ne 'Completed'){return $entry}
    return $null
}
function Clear-LauncherRecoveryQueues {
    $directory=(Get-LauncherConfigRoot $Config.ConfigFilePath);$root=Join-Path $directory 'restore';$keep=''
    Assert-InstanceReplacementDirectory $root $directory
    $pending=Join-Path $directory 'launcher-import.pending.json'
    if($Config.ImportOfflineActive){
        $active=ConvertFrom-Json ([IO.File]::ReadAllText($pending))
        if($active.Token -notmatch '^[a-f0-9]{32}$'){throw 'The active import staging identity is invalid. Queue cleanup stopped.'}
        $keep=Join-Path $Config.RestoreStateDirectory ('import-'+$active.Token)
        Assert-InstanceReplacementDirectory $keep $root
    }elseif([IO.File]::Exists($pending)){Remove-LauncherQueueItem $pending $directory}
    if([IO.Directory]::Exists($root)){
        foreach($item in @(Get-ChildItem -LiteralPath $root -Force)){Remove-LauncherQueueItem $item.FullName $root $keep}
    }
    $state=(Get-InstanceReplacementPaths $Config).State
    if([IO.Directory]::Exists($state) -and -not ([IO.Path]::GetFullPath($state)).StartsWith([IO.Path]::GetFullPath($root).TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)){
        Assert-InstanceReplacementDirectory $state $directory
        Remove-LauncherQueueItem $state $directory
    }
    $vms=Join-Path $Config.LdPlayerInstallPath 'vms'
    $configRoot=Join-Path $vms 'config'
    if([IO.Directory]::Exists($configRoot)){
        Assert-InstanceReplacementDirectory $configRoot $vms
        foreach($file in @(Get-ChildItem -LiteralPath $configRoot -File -Force)){
            if($file.Name -match '^leidian\d+[.]config[.]cleanup-[a-f0-9]{32}[.]tmp(?:[.]write[.]tmp)?$'){Remove-LauncherQueueItem $file.FullName $vms}
        }
    }
    foreach($item in @(Get-ChildItem -LiteralPath $vms -Force)){
        if($item.PSIsContainer -and $item.Name -match '^leidian\d+$'){
            Assert-InstanceReplacementDirectory $item.FullName $vms
            foreach($file in @(Get-ChildItem -LiteralPath $item.FullName -Force -File)){
                if($file.Name -match '^(?:data|sdcard)[.]vmdk[.](?:recovery|sd-replace)-[a-f0-9]{32}[.]tmp$|^(?:data|sdcard)[.]vmdk[.]copy[.]tmp$'){Remove-LauncherQueueItem $file.FullName $vms}
            }
        }elseif($item.Name -match '^[.](?:joiner|launcher)-(?:template|replacement|reset|cleanup)-\d+-[a-f0-9]{32}$|^[.]launcher-import-(?:reserved|created)-\d+[.]json$'){
            Remove-LauncherQueueItem $item.FullName $vms
        }
    }
    Write-Host 'All loading, recovery, replacement and pending-update queues were cleared.'
}
function Get-EmulatorPoolSetupCandidates {
    param($Records,$Scheduler,$LaunchGate,[datetime]$Now=[datetime]::UtcNow)
    $eligible=@($Records|Where-Object{-not $_.BusyRole -and $_.Status -eq 'NeedsSetup' -and $_.NextCheckAt -le $Now})
    foreach($record in @($eligible|Sort-Object @{Expression={if(Test-EmulatorPoolReplacementQueued $_){0}elseif($Scheduler.Active.ContainsKey([int]$_.Id)){1}else{2}}},@{Expression={[int]$_.Id}})){
        $reserved=$Scheduler.Active.ContainsKey([int]$record.Id)
        $row=if($Scheduler.Inventory){$Scheduler.Inventory[[int]$record.Id]}else{$null}
        $running=$row -and ($row.ProcessId -gt 0 -or $row.AndroidStarted)
        if((Test-EmulatorPoolReplacementQueued $record) -or $reserved -or $running -or (-not $LaunchGate.Busy -and (-not $LaunchGate.Owner -or $record.LaunchOwner -ceq $LaunchGate.Owner))){$record}
    }
}
function Sync-EmulatorPoolReplacementPriority {
    param($Records,$Scheduler)
    $Scheduler.ReplacementPriorityIds=@($Records|Where-Object{Test-EmulatorPoolReplacementQueued $_}|ForEach-Object{[int]$_.Id}|Sort-Object -Unique)
    $Scheduler.DispatchedSetupIds=@($Records|Where-Object{$_.BusyRole -eq 'Setup'}|ForEach-Object{[int]$_.Id}|Sort-Object -Unique)
}
function Initialize-EmulatorPoolReplacementPriority {
    param($Records,$Settings)
    $pending=@{}
    foreach($entry in @(Get-PendingInstanceReplacements $Settings)){$pending[[int]$entry.OldId]=$true}
    foreach($record in $Records){
        $id=[int]$record.Id
        if($pending.ContainsKey($id) -or (-not $Settings.LauncherVpnOnly -and (Read-PendingDataReplacement $Settings $id))){
            $record.StartupReplacementPriority=$true
        }
    }
    $ids=@($Records|Where-Object{$_.StartupReplacementPriority}|ForEach-Object{[int]$_.Id}|Sort-Object)
    if($ids.Count){Write-Host ('Queued replacements run first: '+($ids -join ', ')+'. Remaining emulators follow in ascending ID order.')}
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
    Request-NoRootReplacement ("ADB connection failure confirmed by 3 fresh probes ($($FailureKind.ToLowerInvariant())).") -AdbConnection
}
function Select-EmulatorPoolMonitorCandidate {
    param($Candidates,[int]$LastId)
    if(-not $Candidates.Count){return $null}
    if(Test-EmulatorPoolReplacementQueued $Candidates[0]){return $Candidates[0]}
    $next=@($Candidates|Where-Object{$_.Id -gt $LastId})|Select-Object -First 1
    if($next){return $next}
    return $Candidates[0]
}
function Reset-DataReplacementRuntime {
    $script:PendingInstanceReplacement=$false;$script:PendingEmulatorRestore=$null
    $script:PendingRecoveryKind=$null;$script:PendingRecoveryReason=$null;$script:PackageCheckRestartPending=$false
    $script:ActiveDataReplacementToken=$null
    $script:NoRootAdbCheckedBoot=0;$script:NoRootReadyBoot=0;$script:RequiredAppsCheckedKey=$null
    $script:CurrentEmulatorInstance=$null;$script:StartupFailureCount=0;$script:VpnVerifiedBoot=0
    $script:EmulatorUptimeProcessId=0;$script:FlowTimeoutCounts=@{}
    $script:HybridApps=$null;$script:HybridBoot=0;$script:HybridCapture=$null;$script:HybridPresenceSamples=$null;$script:BothAppsVpnRecovery=$null
    $script:AppWindowSnapshotTicks=0;$script:NoRootCrashCheckTicks=0;$script:PoolPendingRecovery=$null
    $script:PoolAppState=$null;$script:GameLinkSentAt=@{}
    Reset-AppCrashTracking;Reset-PackageCheckRecovery;Clear-ProcessCheckCache
    $script:VpnConnectionFailureCount=0;$script:VpnFailureBoot=0;$script:VpnRestartPending=$false
    $script:PiaReaderBoot=0;$script:PiaReaderPath=$null;$script:PiaVerifiedGroup=$null;$script:PiaRejected=@{};$script:PiaRecoveryPending=$false;$script:PiaRecoveryBoot=0;$script:PiaSelectedLocation=$null;$script:PiaPendingProtected=$null;$script:PiaCaptureRetryBoot=0;$script:PiaOpeningState=$null
    $script:HybridForceJoinAfterRecovery=$true
}
function Write-ReplacementCleanupMetadata {
    param([string]$Path,[string]$Text,[string]$Parent,[string]$Token)
    Assert-InstanceReplacementDirectory $Path $Parent
    if([IO.File]::Exists($Path)){return}
    $temporary=$Path+'.cleanup-'+$Token+'.tmp';Assert-InstanceReplacementDirectory $temporary $Parent
    try{
        Write-ReplacementTextFile $temporary $Text $Parent
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before publishing old-ID cleanup metadata.')}
        [IO.File]::Move($temporary,$Path)
    }finally{if([IO.File]::Exists($temporary)){[IO.File]::Delete($temporary)}}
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
        $limit=2;if($Config.AppAttemptFailureLimit){$limit=[int]$Config.AppAttemptFailureLimit}
        Request-NoRootReplacement "App/game attempt limit reached ($($script:AppAttemptFailureCounts[$Config.GamePackage])/$limit): $Reason"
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
function Assert-LauncherEndpointProxy {
    param([string]$Value)
    if([string]::IsNullOrWhiteSpace($Value)){return}
    Initialize-HybridStatusNative
    try{$null=[LauncherPcPresence]::CreateProxy($Value)}catch{throw 'RobloxEndpointProxy must be blank or login:password@hostname:port.'}
}
function Get-HybridSavedAccounts {
    $root=Get-DiskBackupRoot $Config
    $selection=(@($Config.LdPlayerIds|Sort-Object -Unique) -join ',')+'|'+($Config.GamePackages -join ',')
    if($script:HybridAccounts -and $script:HybridAccountsSelection -ceq $selection -and $script:HybridAccountsCheckedUtc -and ([datetime]::UtcNow-$script:HybridAccountsCheckedUtc).TotalSeconds -lt 60){return $script:HybridAccounts}
    $paths=@(foreach($id in @($Config.LdPlayerIds|Sort-Object -Unique)){foreach($pkg in $Config.GamePackages){Join-Path $root "$id\$pkg\account.json"}})
    $key=(@(foreach($path in $paths){if([IO.File]::Exists($path)){$f=Get-Item -LiteralPath $path;$path+':'+$f.Length+':'+$f.LastWriteTimeUtc.Ticks}}) -join '|')
    if($script:HybridAccountsKey -ceq $key -and $script:HybridAccounts){return $script:HybridAccounts}
    $accounts=@{}
    foreach($id in @($Config.LdPlayerIds|Sort-Object -Unique)){
        foreach($pkg in $Config.GamePackages){
            $path=Join-Path $root "$id\$pkg\account.json";Assert-InstanceReplacementDirectory $path $root
            if(-not [IO.File]::Exists($path)){continue}
            $entry=ConvertFrom-Json ([IO.File]::ReadAllText($path));$user=0L
            if($entry.emulatorId -eq $id -and $entry.package -ceq $pkg -and [long]::TryParse([string]$entry.userId,[ref]$user) -and $user -gt 0){$accounts["$id|$pkg"]=$user}
        }
    }
    $script:HybridAccountsKey=$key;$script:HybridAccounts=$accounts;$script:HybridAccountsSelection=$selection;$script:HybridAccountsCheckedUtc=[datetime]::UtcNow
    return $accounts
}
function Get-HybridAppState {
    param($Instance)
    if($script:HybridBoot -ne $Instance.ProcessId -or -not $script:HybridApps -or $script:HybridForceJoinAfterRecovery){
        $script:HybridBoot=$Instance.ProcessId;$script:HybridApps=@{};$script:HybridPresenceSamples=@{}
        foreach($package in $Config.GamePackages){$script:HybridApps[$package]=@{Ready=$false;AttemptId=$null;LinkSentUtc=$null;JoiningUtc=$null;LastState='';LastNegativeTicks=0L;NegativeCount=0;Opened=$false;OpenedUtc=$null;OpenRequestUtc=$null;RecoveryCheckUtc=$null;RecoveryPending=$false;RecoveryCloseCompleted=$false;RecoveryReason='';NeedsFreshJoin=[bool]$script:HybridForceJoinAfterRecovery}}
        $script:HybridForceJoinAfterRecovery=$false
    }
    return $script:HybridApps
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
    static bool busy;
    static DateTime next=DateTime.MinValue;
    static string failure="Waiting for a Roblox endpoint response.";
    static int failures;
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
    public static LauncherPresenceResult Get(long id,long[] ids,int interval,string stop){
        return Get(id,ids,interval,stop,"");
    }
    public static LauncherPresenceResult Get(long id,long[] ids,int interval,string stop,string proxy){
        lock(gate){
            requested.Clear();
            foreach(long user in ids)if(user>0)requested.Add(user);
            if(id>0)requested.Add(id);
            DateTime now=DateTime.UtcNow;
            if(!busy&&now>=next&&!File.Exists(stop)){
                busy=true;var batch=new List<long>(requested);batch.Sort();
                Task.Run(delegate{Fetch(batch,Math.Max(3,interval),stop,proxy);});
            }
            LauncherPresenceResult value;
            int batchDelay=Math.Max(interval,((requested.Count+49)/50)*2);
            if(results.TryGetValue(id,out value)&&now.Ticks-value.SampleTicks<=TimeSpan.FromSeconds(Math.Max(10,batchDelay*2)).Ticks){
                return new LauncherPresenceResult{Available=true,Type=value.Type,SampleTicks=value.SampleTicks};
            }
            return new LauncherPresenceResult{Available=false,Error=failure};
        }
    }
    static void Fetch(List<long> ids,int interval,string stop,string proxy){
        int delay=Math.Max(interval,((ids.Count+49)/50)*2);string error="";
        int received=0;bool cancelled=false;
        lock(gate){requestedCount=ids.Count;returnedCount=0;}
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
                            foreach(long user in batch)results.Remove(user);
                            foreach(object item in rows){
                                var row=item as Dictionary<string,object>;object user,kind;
                                if(row==null||!row.TryGetValue("userId",out user)||!row.TryGetValue("userPresenceType",out kind))continue;
                                long number=Convert.ToInt64(user);int type=Convert.ToInt32(kind);
                                if(batch.Contains(number)&&type>=0&&type<=3){results[number]=new LauncherPresenceResult{Available=true,Type=type,SampleTicks=ticks};seen.Add(number);}
                            }
                            received+=seen.Count;returnedCount=received;
                        }
                    }
                }catch(WebException ex){
                    var response=ex.Response as HttpWebResponse;
                    if(response!=null){using(response){
                        int status=(int)response.StatusCode,retry;
                        lock(gate){httpStatus=status;rateLimit=response.Headers["x-ratelimit-limit"]??"";rateRemaining=response.Headers["x-ratelimit-remaining"]??"";}
                        if(status==429){delay=60;if(Int32.TryParse(response.Headers["Retry-After"],out retry))delay=Math.Max(delay,Math.Min(3600,retry));}
                        error="Roblox endpoint HTTP "+status+". Will retry.";
                    }}else error="Roblox endpoint connection failed. Will retry.";
                    throw new IOException(error);
                }finally{request.Abort();}
            }
        }catch(Exception){if(error.Length==0)error="Roblox endpoint is unavailable. Will retry.";}
        finally{
            lock(gate){
                if(error.Length>0){failures++;results.Clear();delay=Math.Max(delay,Math.Min(60,3*(1<<Math.Min(failures,4))));failure=error;}
                else{failures=0;failure="Waiting for a Roblox endpoint response.";}
                lastCompletedTicks=DateTime.UtcNow.Ticks;
                if(cancelled){endpointState="Stopped";endpointError="";}
                else if(error.Length>0){endpointState="Error";endpointError=error;}
                else if(ids.Count>0&&received==ids.Count){endpointState="Success";endpointError="";lastSuccessTicks=lastCompletedTicks;freshUntilTicks=DateTime.UtcNow.AddSeconds(Math.Max(10,delay*2)).Ticks;}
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
    if($script:PendingInstanceReplacement -or $script:PendingEmulatorRestore){
        $failure=[OperationCanceledException]::new('Pending recovery must finish before checking Roblox endpoint status.')
        $failure.Data['PoolNeedsSetup']=$true;throw $failure
    }
    if($script:CurrentEmulatorInstance){Sync-AppCrashBoot -BootIdentity ([long]$script:CurrentEmulatorInstance.ProcessId)}
    if($script:AppAttemptReplacementPending){
        $Config=$Config.Clone();$Config.GamePackage=[string]$script:AppAttemptReplacementPending
        Request-NoRootReplacement 'The app/game attempt limit was already reached. Completing data replacement before checking Roblox endpoint status.'
    }
    if($script:AppCrashRestartPending){
        $Config=$Config.Clone();$Config.GamePackage=[string]$script:AppCrashRestartPending
        Request-NoRootReplacement 'The Android crash limit was already reached. Completing recovery before checking Roblox endpoint status.'
    }
}
function Invoke-HybridBothAppVpnRecovery {
    param($Instance,$Apps,[switch]$Confirmed)
    if($script:PoolRole -ne 'Setup' -or $Config.LauncherVpnOnly -or -not $Instance -or -not $Apps){return $false}
    $packages=@($Config.GamePackages|Select-Object -Unique)
    if($packages.Count -ne 2){return $false}
    $base=$Config
    try{
        if($script:BothAppsVpnRecovery -and $script:BothAppsVpnRecovery.Boot -ne $Instance.ProcessId){$script:BothAppsVpnRecovery=$null}
        if(-not $script:BothAppsVpnRecovery){
            foreach($package in $packages){
                $app=$Apps[$package]
                if(-not $app){return $false}
                if($app.OpenRequestUtc -and ([datetime]::UtcNow-$app.OpenRequestUtc).TotalSeconds -lt [math]::Max(1,[int]$Config.LauncherOpenTimeout)){return $false}
                if($app.LinkSentUtc -and ([datetime]::UtcNow-$app.LinkSentUtc).TotalSeconds -lt [math]::Max(1,[int]$Config.GameJoinTimeout)){return $false}
            }
            $states=@{}
            foreach($package in $packages){
                $Config=$base.Clone();$Config.GamePackage=$package;$Config.LauncherPackage=$package
                try{$states[$package]=Get-LauncherSessionState}
                catch [InvalidOperationException]{
                    $failure=$_.Exception
                    for($depth=0;$failure -and $depth -lt 12 -and -not $failure.Data['GameStatusReadFailed'];$depth++){$failure=$failure.InnerException}
                    if(-not $failure -or -not $failure.Data['GameStatusReadFailed']){throw}
                    $states[$package]='Unknown';$script:AppWindowSnapshotTicks=0
                }
            }
            if(@($states.Values|Where-Object{$_ -notin @('Closed','Unknown','Minimized','Crashed','NotResponding','Disconnected')}).Count){return $false}
            if(-not $Confirmed -and @($states.Values|Where-Object{$_ -in @('Unknown','Minimized')}).Count){return $false}
            $script:BothAppsVpnRecovery=@{Boot=$Instance.ProcessId;Phase='Closing';PreviousLocation=[string]$script:PiaSelectedLocation}
            foreach($package in $packages){
                $Config=$base.Clone();$Config.GamePackage=$package;$Config.LauncherPackage=$package
                $key=Get-AppAttemptFailureKey $package
                if($key){Register-AppAttemptFailure -Package $package -AttemptKey $key -Reason 'Both game apps need recovery.'}
            }
            Assert-HybridRecoveryPrecedence
            Write-FlowStatus 'Both game apps need recovery. Checking Android before reconnecting VPN.' -Key BothAppsVpn -Emulator
        }
        $Config=$base
        Enter-EmulatorLoadingSlot
        if($script:BothAppsVpnRecovery.Phase -eq 'Closing'){
            if(-not (Test-EmulatorResponsive -InstanceInfo $Instance)){
                $script:BothAppsVpnRecovery=$null
                Close-NoRootManagedInstance
                $signal=[OperationCanceledException]::new('Android is not responding. Emulator closed; normal startup recovery is queued.')
                $signal.Data['PoolNeedsSetup']=$true;throw $signal
            }
            Close-HybridAppsForVpnRecovery
            foreach($package in $packages){
                $app=$Apps[$package]
                $app.Ready=$false;$app.AttemptId=$null;$app.LinkSentUtc=$null;$app.JoiningUtc=$null;$app.Opened=$false;$app.OpenedUtc=$null;$app.OpenRequestUtc=$null
                $app.RecoveryPending=$true;$app.RecoveryCloseCompleted=$true;$app.RecoveryReason='Both apps needed VPN recovery.';$app.NeedsFreshJoin=$true
                $app.RecoveryCheckUtc=$null;$app.NegativeCount=0;$app.LastNegativeTicks=0L;$app.LastState='Closed'
            }
            $script:AppWindowSnapshotTicks=0;$script:HybridCapture=$null;$script:HybridPresenceSamples=@{}
            $script:VpnVerifiedBoot=0;$script:PiaAssumedBoot=0;$script:PiaRecoveryPending=$false;$script:PiaPendingProtected=$null;$script:PiaRejected=@{}
            Reject-LauncherPiaLocation ([string]$script:BothAppsVpnRecovery.PreviousLocation)
            $script:BothAppsVpnRecovery.Phase='VPN'
            Write-FlowStatus 'Apps closed. Reconnecting PIA before reopening the games.' -Key BothAppsVpn -Emulator
        }
        $script:RecoveryScope='VPN';Ensure-SessionVpn;$script:RecoveryScope='Game'
        $script:BothAppsVpnRecovery=$null
        Write-FlowStatus 'VPN recovery completed. Resuming game setup.' -Key BothAppsVpn -Emulator
        return $true
    }finally{$Config=$base}
}
function Confirm-HybridUnavailableAppState {
    param([string]$State,[string]$Package,$App,[string]$Detail='')
    $App.Ready=$false
    $timeout=10;if($Config.AppStateRecoveryTimeout){$timeout=[int]$Config.AppStateRecoveryTimeout}
    $sample=if($script:HybridPresenceSamples){$script:HybridPresenceSamples[$Package]}else{$null}
    $reason=if($Detail){' '+$Detail}elseif($State -eq 'Unknown' -and $sample -and -not $sample.Available){' '+$sample.Error}else{''}
    $label=if($State -eq 'Minimized'){'Hidden'}else{$State}
    if($script:PoolRole -eq 'Monitor'){
        if(-not $App.AttemptId){$App.AttemptId=[guid]::NewGuid().ToString('N')}
        $App.RecoveryCheckUtc=$null
        Write-FlowStatus ("$label. Queued for a setup check (${timeout}s)."+$reason) -Key Status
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
    if($script:HybridApps){foreach($app in $script:HybridApps.Values){$app.RecoveryCheckUtc=$null}}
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
    $limit=2;if($Config.AppAttemptFailureLimit){$limit=[int]$Config.AppAttemptFailureLimit}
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
    if(Invoke-HybridBothAppVpnRecovery -Instance $script:CurrentEmulatorInstance -Apps $script:HybridApps -Confirmed){return}
    $App.RecoveryPending=$true;$App.RecoveryReason=$Reason;$App.NeedsFreshJoin=$true
    if($script:PoolRole -eq 'Setup'){Register-GameAttemptFailure -Reason $Reason}
    $App.Ready=$false;$App.AttemptId=$null;$App.LinkSentUtc=$null;$App.JoiningUtc=$null;$App.Opened=$false;$App.OpenedUtc=$null;$App.OpenRequestUtc=$null;$App.NegativeCount=0;$App.LastNegativeTicks=0L;$App.RecoveryCheckUtc=$null
    $script:AppWindowSnapshotTicks=0;$script:HybridCapture=$null
    $script:PoolActivePackage=$Package;$script:RecoveryScope='Game'
    if($script:PoolRole -eq 'Monitor'){
        $null=Request-MonitorQuickRecovery -Package $Package
        Assert-PoolSetupTurn
    }
    if(-not (Test-EmulatorResponsive)) {
        Close-NoRootManagedInstance
        $failure=[OperationCanceledException]::new('Android is not responding. The emulator is closed and queued for a fresh setup turn.')
        $failure.Data['PoolNeedsSetup']=$true;throw $failure
    }
    Invoke-Ld -Arguments @('killapp','--index',"$InstanceIndex",'--packagename',$Package)|Out-Null
    $App.RecoveryCloseCompleted=$true
    Write-FlowStatus ($Reason+' App closed; reopening through setup.') -Key Recovery
}
function Close-HybridAppsForVpnRecovery {
    $installed=Invoke-Android 'shell pm list packages -3 && echo LAUNCHER_APP_LIST_DONE'
    if($installed -notmatch '(?m)^LAUNCHER_APP_LIST_DONE\s*$'){throw [TimeoutException]::new('Could not list apps before VPN recovery.')}
    $packages=@($Config.GamePackages)+@('com.privateinternetaccess.android')
    foreach($line in ($installed -split '\r?\n')){if($line -match '^package:([A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)+)\s*$'){$packages+=$Matches[1]}}
    $packages=@($packages|Where-Object{$_ -match '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$'}|Sort-Object -Unique)
    $command='shell for p in '+($packages -join ' ')+'; do if ! am force-stop $p; then echo APP_CLOSE_FAILED:$p; exit 1; fi; if pidof $p >/dev/null 2>&1; then echo APP_CLOSE_FAILED:$p; exit 1; fi; done; echo LAUNCHER_APPS_CLOSED'
    $reply=Invoke-Android $command
    if($reply -match 'APP_CLOSE_FAILED:' -or $reply -notmatch '(?m)^LAUNCHER_APPS_CLOSED\s*$'){throw [TimeoutException]::new('Apps have not all closed. VPN recovery will retry before reconnecting.')}
    $script:PiaCaptureRetryBoot=0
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
function Get-HybridPresence {
    param([string]$Package=$Config.GamePackage)
    Initialize-HybridStatusNative
    $accounts=Get-HybridSavedAccounts;$key="$InstanceIndex|$Package"
    if(-not $accounts.ContainsKey($key)){return @{Available=$false;Type=-1;SampleTicks=0L;Error='Saved user ID is missing for this app.'}}
    $ids=[long[]]@($accounts.Values|Sort-Object -Unique)
    return [LauncherPcPresence]::Get([long]$accounts[$key],$ids,[math]::Max(3,$Config.GameCheckInterval),[string]$Config.StopFilePath,[string]$Config.RobloxEndpointProxy)
}
function Resolve-HybridGameStatusReadFailure {
    param([Exception]$Failure)
    if($script:PoolRole -notin @('Monitor','Setup') -or $script:PendingInstanceReplacement -or $script:PendingEmulatorRestore -or $script:ReplacementFileTransaction){return $false}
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
function Copy-CurrentInstanceReplacementSd {
    param($Settings,$Journal,[string]$Target)
    $vms=Join-Path $Settings.LdPlayerInstallPath 'vms'
    $source=Join-Path $vms "leidian$($Journal.OldId)\sdcard.vmdk"
    if($Journal.SdSource -cne 'CurrentInstance' -or -not $Journal.CurrentSdHash -or [IO.Path]::GetFullPath([string]$Journal.CurrentSdPath) -ine [IO.Path]::GetFullPath($source)){
        throw 'The current-instance SD disk does not match the replacement journal. Old emulator files were kept.'
    }
    Assert-MovedInstanceSourceClosed $Settings $Journal.OldId
    Copy-BackupReplacementDisk $Settings $source $Target $Journal.SdLength $Journal.CurrentSdHash $Journal.SourceSdUuid $Journal.SdUuid -SourceRoot $vms
    Set-TemplateDiskHostUuid $Target $Journal.SdUuid
    $receiptPath=$Target+'.verified.json'
    $record=ConvertFrom-Json ([IO.File]::ReadAllText($receiptPath));$item=Get-Item -LiteralPath $Target
    if($record.TargetTicks -ne $item.LastWriteTimeUtc.Ticks){
        Write-TemplateStageManifest $receiptPath @{SourceHash=$Journal.CurrentSdHash;TargetHash=(Get-FileHash -LiteralPath $Target).Hash;TargetTicks=$item.LastWriteTimeUtc.Ticks}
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
        $script:PendingInstanceReplacement=$true
        Set-EmulatorLiveObservation -AppState Crashed -Package $package
        Request-NoRootReplacement "Android crash limit reached ($count/$($Config.AppCrashLimit))."
    }
}
function Save-OfflineEmulatorBackup {
    param($Settings,[int]$Id,$Sources,$Accounts)
    if(@($Accounts.PackageIssues).Count){throw 'Package preflight has not passed. No backup was started.'}
    Assert-AllBackupEmulatorsClosed $Settings
    $root=Get-DiskBackupRoot $Settings;$null=[IO.Directory]::CreateDirectory($root);Protect-DiskBackupDirectory $root
    $target=Join-Path $root "$Id";$stage=Join-Path $root ".pending-$Id"
    foreach($path in @($target,$stage)){Assert-InstanceReplacementDirectory $path $root}
    if(Get-DiskBackupEntry $Settings $Id){return}
    Apply-LauncherBackupConfig $Settings $Id
    if([IO.Directory]::Exists($target)){throw "Backup $Id has partial files outside its staging folder. They were kept for inspection."}
    $null=[IO.Directory]::CreateDirectory($stage)
    $progressPath=Join-Path $stage 'progress.json';$progress=@{}
    if([IO.File]::Exists($progressPath)){
        $saved=ConvertFrom-Json ([IO.File]::ReadAllText($progressPath))
        if($saved.Id -ne $Id){throw 'The backup staging folder belongs to another emulator.'}
        foreach($property in $saved.Files.PSObject.Properties){$progress[$property.Name]=$property.Value}
    }
    $locks=New-Object 'System.Collections.Generic.List[object]'
    try{
        foreach($name in $Sources.Keys){$locks.Add([IO.File]::Open($Sources[$name],[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read))}
        $files=@{}
        foreach($name in @('data.vmdk','sdcard.vmdk','leidian.config','leidian.vbox')){
            if(@($Accounts.PackageIssues).Count){throw 'Package preflight has not passed. No backup was started.'}
    Assert-AllBackupEmulatorsClosed $Settings
            $source=$Sources[$name];$item=Get-Item -LiteralPath $source;$copy=Join-Path $stage $name;$previous=$progress[$name]
            $valid=$previous -and $previous.SourceTicks -eq $item.LastWriteTimeUtc.Ticks -and $previous.Length -eq $item.Length -and [IO.File]::Exists($copy)
            if($valid){$valid=(Get-Item -LiteralPath $copy).Length -eq $previous.Length -and (Get-FileHash -LiteralPath $copy).Hash -ieq $previous.Sha256}
            if(-not $valid){
                Write-Host "Backing up LDPlayer $Id : $name"
                $hash=[LauncherOfflineSession]::CopyVerified($source,$copy,[string]$Settings.StopFilePath,$true)
                if((Get-Item -LiteralPath $copy).Length -ne $item.Length -or (Get-FileHash -LiteralPath $copy).Hash -ine $hash){throw 'The disk backup copy did not verify. It remains incomplete.'}
                $previous=@{Length=$item.Length;Sha256=$hash;SourceTicks=$item.LastWriteTimeUtc.Ticks}
                $progress[$name]=$previous;Write-TemplateStageManifest $progressPath @{Id=$Id;Files=$progress}
            }
            $files[$name]=@{Length=$previous.Length;Sha256=$previous.Sha256}
        }
        foreach($package in $Settings.GamePackages){
            $account=$Accounts[$package]
            if($account.Missing.Count){throw 'Account preflight has not passed. No complete backup was published.'}
            $folder=Join-Path $stage $package;$null=[IO.Directory]::CreateDirectory($folder)
            Write-ReplacementTextFile (Join-Path $folder '.ROBLOSECURITY') $account.Session $root
            Write-TemplateStageManifest (Join-Path $folder 'account.json') @{userId=$account.Profile.userId;username=$account.Profile.username;displayName=$account.Profile.displayName;emulatorId=$Id;package=$package}
        }
        if(@($Accounts.PackageIssues).Count){throw 'Package preflight has not passed. No backup was started.'}
    Assert-AllBackupEmulatorsClosed $Settings
        Write-TemplateStageManifest (Join-Path $stage 'manifest.json') @{Version=1;Kind='EmulatorDiskBackup';OwnerId=$Id;SourceId=$Id;SavedUtc=[datetime]::UtcNow.ToString('o');Files=$files;Packages=@($Settings.GamePackages)}
        [IO.Directory]::Move($stage,$target)
        $null=Get-DiskBackupEntry $Settings $Id -Verify
        Write-Host "LDPlayer $Id backup completed and verified."
    }finally{foreach($handle in $locks){$handle.Dispose()}}
}
function Get-LauncherTemplateFileStatus {
    param($Settings)
    $install=[string]$Settings.LdPlayerInstallPath
    if(-not $install -and $Settings.LdConsolePath){$install=[IO.Path]::GetDirectoryName([string]$Settings.LdConsolePath)}
    if(-not $install){$install='C:\LDPlayer\LDPlayer9'}
    $install=[IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($install.Trim('"')))
    $vms=Join-Path $install 'vms';$vm=Join-Path $vms 'leidian0';$config=Join-Path $vms 'config\leidian0.config'
    Assert-InstanceReplacementDirectory $vms $install
    $missing=New-Object 'System.Collections.Generic.List[string]'
    $registration=$null
    foreach($name in @('leidian.vbox','leidian.vbox-prev','.joiner-recovered.vbox')){
        $candidate=Join-Path $vm $name;Assert-InstanceReplacementDirectory $candidate $vms
        if([IO.File]::Exists($candidate) -and ([IO.FileInfo]$candidate).Length -gt 0){$registration=$candidate;break}
    }
    if(-not $registration){$missing.Add((Join-Path $vm 'leidian.vbox'))}
    $data=Join-Path $vm 'data.vmdk';$sd=Join-Path $vm 'sdcard.vmdk'
    foreach($path in @($data,$sd,$config)){
        Assert-InstanceReplacementDirectory $path $vms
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
        Assert-InstanceReplacementDirectory $legacy $directory
        foreach($item in @(Get-ChildItem -LiteralPath $legacy -Recurse -Force)){Assert-InstanceReplacementDirectory $item.FullName $legacy}
        [IO.Directory]::Delete($legacy,$true)
    }
    foreach($folder in @(Get-ChildItem -LiteralPath $Config.RestoreStateDirectory -Directory -ErrorAction SilentlyContinue|Where-Object{$_.Name -match '^offline-read-[a-f0-9]{32}$'})){
        Assert-InstanceReplacementDirectory $folder.FullName $Config.RestoreStateDirectory
        foreach($item in @(Get-ChildItem -LiteralPath $folder.FullName -Recurse -Force)){Assert-InstanceReplacementDirectory $item.FullName $Config.RestoreStateDirectory}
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
function Copy-SavedInstanceReplacementSd {
    param($Settings,$Journal,[string]$Target)
    $source=Join-Path $Journal.BackupDirectory 'sdcard.vmdk'
    Copy-BackupReplacementDisk $Settings $source $Target $Journal.SdLength $Journal.BackupSdHash $Journal.SourceSdUuid $Journal.SdUuid
    Set-TemplateDiskHostUuid $Target $Journal.SdUuid
    $receiptPath=$Target+'.verified.json';$receipt=ConvertFrom-Json ([IO.File]::ReadAllText($receiptPath));$item=Get-Item -LiteralPath $Target
    if($receipt.TargetTicks -ne $item.LastWriteTimeUtc.Ticks){Write-TemplateStageManifest $receiptPath @{SourceHash=$Journal.BackupSdHash;TargetHash=(Get-FileHash -LiteralPath $Target).Hash;TargetTicks=$item.LastWriteTimeUtc.Ticks}}
}
function Update-DiskBackupWarningUi {
    if(-not $Ui -or -not $Ui.Form){return}
    $path=Join-Path $Ui.Directory 'backup-warning.json'
    if(-not [IO.File]::Exists($path)){return}
    try{$notice=ConvertFrom-Json ([IO.File]::ReadAllText($path))}catch{return}
    Set-LauncherUiProperty $Ui.Backup Text 'Backup blocked: account details are missing. See warning and live log.'
    Set-LauncherUiProperty $Ui.Backup ForeColor ([Drawing.Color]::FromArgb(255,185,95))
    if($notice.Token -and $Ui.LastDiskBackupWarning -cne $notice.Token){
        $Ui.LastDiskBackupWarning=$notice.Token
        Show-DiskBackupWarning -Message ([string]$notice.Message)
    }
}
function Show-DiskBackupWarning {
    param([string]$Message)
    [Windows.Forms.MessageBox]::Show($Ui.Form,$Message,'Backup blocked',[Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
}
function Set-DiskBackupNotice {
    param([string[]]$Issues)
    $directory=(Get-LauncherConfigRoot $Config.ConfigFilePath)
    $notice=@{Token=[guid]::NewGuid().ToString('N');Message=('No new backups were created. Missing or unreadable packages/account data:'+"`r`n`r`n"+($Issues -join "`r`n")+"`r`n`r`nInstall missing packages or log in to the affected game apps. Close all emulators, then start again.");CreatedUtc=[datetime]::UtcNow.ToString('o')}
    Write-TemplateStageManifest (Join-Path $directory 'backup-warning.json') $notice
}
function Get-DiskBackupEntry {
    param($Settings=$Config,[int]$Id=$InstanceIndex,[switch]$Verify)
    $root=Get-DiskBackupRoot $Settings;$directory=Join-Path $root "$Id"
    Assert-InstanceReplacementDirectory $directory $root
    $path=Join-Path $directory 'manifest.json'
    if(-not [IO.File]::Exists($path)){return $null}
    $entry=ConvertFrom-Json ([IO.File]::ReadAllText($path))
    if($entry.Version -ne 1 -or $entry.Kind -cne 'EmulatorDiskBackup' -or $entry.OwnerId -ne $Id -or $entry.SourceId -lt 0){throw "Backup $Id has invalid ownership metadata."}
    foreach($name in @('data.vmdk','sdcard.vmdk','leidian.vbox','leidian.config')){
        $record=$entry.Files.$name;$file=Join-Path $directory $name
        Assert-InstanceReplacementDirectory $file $root
        if(-not $record -or $record.Length -le 0 -or $record.Sha256 -notmatch '^[A-Fa-f0-9]{64}$' -or -not [IO.File]::Exists($file)){return $null}
        $item=Get-Item -LiteralPath $file
        if($item.Length -ne $record.Length){throw "Backup $Id contains an incomplete $name."}
        if($Verify -and (Get-FileHash -LiteralPath $file).Hash -ine $record.Sha256){throw "Backup $Id failed $name verification. Its files were preserved."}
    }
    return @{Directory=$directory;Manifest=$entry}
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
function Initialize-OfflineDiskNative {
    if('LauncherOfflineDisk' -as [type]){return}
    $gate=[string]::Intern('Launcher.OfflineDisk');[Threading.Monitor]::Enter($gate)
    try{if(-not ('LauncherOfflineDisk' -as [type])){Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Diagnostics;

public sealed partial class LauncherOfflineDisk : IDisposable {
    readonly FileStream file;
    readonly long capacity, grain, directory;
    readonly int entries;
    readonly Dictionary<long,byte[]> tables=new Dictionary<long,byte[]>();
    long fsBase;
    int blockSize,inodeSize,descSize;
    uint inodesPerGroup;
    static ushort U16(byte[] b,int p){return BitConverter.ToUInt16(b,p);}
    static uint U32(byte[] b,int p){return BitConverter.ToUInt32(b,p);}
    static long U64(byte[] b,int p){ulong n=BitConverter.ToUInt64(b,p);if(n>Int64.MaxValue)throw new IOException("Disk offset exceeds supported range.");return (long)n;}
    public LauncherOfflineDisk(string path):this(path,false){}
    LauncherOfflineDisk(string path,bool writable){
        file=new FileStream(path,FileMode.Open,writable?FileAccess.ReadWrite:FileAccess.Read,writable?FileShare.None:FileShare.Read);
        try {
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
        if(offset<0||count<0||offset>file.Length-count)throw new IOException("Incomplete disk read.");
        byte[] b=new byte[count];file.Position=offset;int p=0;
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
        long group=(number-1)/inodesPerGroup,index=(number-1)%inodesPerGroup;
        byte[] desc=Read(fsBase+(blockSize==1024?2:1)*(long)blockSize+group*descSize,descSize);
        long table=U32(desc,8)+(descSize>=64?(long)U32(desc,40)*4294967296L:0);
        return Read(checked(fsBase+table*blockSize+index*inodeSize),inodeSize);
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
        if((U16(Inode(number),0)&0xf000)!=0x4000)throw new FileNotFoundException("An account-data directory is missing.");
        byte[] b=Data(number);
        for(int p=0;p+8<=b.Length;){
            uint ino=U32(b,p);int length=U16(b,p+4),n=b[p+6];
            if(length<8||p+length>b.Length||n>length-8)throw new IOException("Invalid directory entry.");
            if(ino!=0&&Encoding.UTF8.GetString(b,p+8,n)==name)return ino;p+=length;
        }throw new FileNotFoundException("An account-data file is missing.");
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

'@}}
    finally{[Threading.Monitor]::Exit($gate)}
}
function Show-LauncherResetTemplateWarning {
    param([string]$Message)
    [Windows.Forms.MessageBox]::Show($Ui.Form,$Message,'Reset blocked: LDPlayer 0 files missing',[Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
}
function Copy-BackupReplacementDisk {
    param($Settings,[string]$Source,[string]$Target,[long]$Length,[string]$Hash,[string]$SourceUuid,[string]$TargetUuid,[string]$SourceRoot='')
    $root=if($SourceRoot){$SourceRoot}else{Get-DiskBackupRoot $Settings};$vms=Join-Path $Settings.LdPlayerInstallPath 'vms'
    Assert-InstanceReplacementDirectory $Source $root
    Assert-InstanceReplacementDirectory $Target $vms
    $receiptPath=$Target+'.verified.json'
    if((Test-ReplacementDiskFile $Target $Length @($SourceUuid,$TargetUuid)) -and [IO.File]::Exists($receiptPath)){
        $receipt=ConvertFrom-Json ([IO.File]::ReadAllText($receiptPath))
        $item=Get-Item -LiteralPath $Target
        if($receipt.SourceHash -ieq $Hash -and $receipt.TargetTicks -eq $item.LastWriteTimeUtc.Ticks){return}
        if($receipt.SourceHash -ieq $Hash -and (Get-FileHash -LiteralPath $Target).Hash -ieq $receipt.TargetHash){return}
    }
    if(-not (Test-ReplacementDiskFile $Source $Length @($SourceUuid))){throw "The replacement source disk is missing or has changed: $Source. Existing emulator and backup files were preserved."}
    $temporary=$Target+'.copy.tmp';Assert-InstanceReplacementDirectory $temporary $vms
    Initialize-OfflineDiskNative
    $copied=[LauncherOfflineSession]::CopyVerified($Source,$temporary,[string]$Settings.StopFilePath,$false)
    if($copied -ine $Hash -or (Get-FileHash -LiteralPath $temporary).Hash -ine $Hash){throw 'Replacement disk contents did not match the saved backup. Installation remains incomplete.'}
    if([IO.File]::Exists($Target)){[IO.File]::Replace($temporary,$Target,[NullString]::Value)}else{[IO.File]::Move($temporary,$Target)}
    Write-TemplateStageManifest $receiptPath @{SourceHash=$Hash;TargetHash=$copied;TargetTicks=(Get-Item -LiteralPath $Target).LastWriteTimeUtc.Ticks}
}
function Read-OfflineBackupAccounts {
    param([string]$DataPath,[string[]]$Packages,[string]$TemporaryRoot)
    Initialize-OfflineDiskNative
    $disk=[LauncherOfflineDisk]::new($DataPath)
    $accounts=@{}
    $stage=Join-Path $TemporaryRoot ('offline-read-'+[guid]::NewGuid().ToString('N'))
    Assert-InstanceReplacementDirectory $stage $TemporaryRoot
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
                    $appStage=Join-Path $stage $package;$null=[IO.Directory]::CreateDirectory($appStage)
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
        Assert-InstanceReplacementDirectory $stage $TemporaryRoot
        foreach($item in @(Get-ChildItem -LiteralPath $stage -Force -Recurse)){Assert-InstanceReplacementDirectory $item.FullName $TemporaryRoot}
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



function Save-AppDataAccountFiles {}


function Start-NoRootBaseEmulator {
    param($InstanceInfo=$null)
    Assert-PoolSetupTurn
    if($script:PendingInstanceReplacement){throw (New-PackageCheckRestartError)}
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
        foreach($process in @(Get-ReplacementSourceHostProcesses -Settings $Config -OldId $InstanceIndex)){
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
    Request-NoRootReplacement "ADB did not respond within $Seconds seconds after Android loaded." -AdbConnection
}

function Request-NoRootReplacement {
    param([string]$Reason,[switch]$AdbConnection)
    if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before queuing recovery.')}
    if($Config.LauncherVpnOnly -and -not $AdbConnection){
        $script:PendingInstanceReplacement=$false;$script:PendingEmulatorRestore=$null
        $script:PendingRecoveryKind=$null;$script:PendingRecoveryReason=$null
        $script:PiaRecoveryPending=$true;$script:PiaRecoveryBoot=$script:AppDataBootIdentity
        Write-FlowStatus ($Reason+' VPN-only mode will retry normal startup/PIA recovery; data replacement is disabled.') -Key VpnOnlyRecovery -Emulator
        $failure=[OperationCanceledException]::new($Reason);$failure.Data['PoolNeedsSetup']=$true;throw $failure
    }
    $script:PendingRecoveryKind=if($AdbConnection){'AdbConnection'}else{'Data'}
    $script:PendingRecoveryReason=$Reason
    $script:PendingInstanceReplacement=$true;$script:PackageCheckRestartPending=$false
    $label=if($AdbConnection){'Instance replacement'}else{'Data replacement'}
    Write-FlowStatus ($Reason+" $label queued.") -Key RecoveryReason -Emulator
    $failure=[OperationCanceledException]::new($Reason)
    $failure.Data['PoolNeedsSetup']=$true;$failure.Data['NoRootReplacementQueued']=$true
    throw $failure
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
    if($Name -ieq 'EnableCloudflare'){return 'EnableVpnCheck'}
    if($Name -ieq 'MaxRestoringInstances'){return 'MaxReplacingInstances'}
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
        LdPlayerOpenTimeout = '120'; LauncherOpenTimeout = '60'; GameJoinTimeout = '120'; GameHomeTimeout = '60'; AppStateRecoveryTimeout = '10'; GameReadyLogMarker = ''
        UniversalAdbInterval = '2'; CommandTimeout = '30'; PollInterval = '1'; MinCheckDelay = '1'; RetryDelay = '2'
        InstanceLaunchDelay = '5'; InstanceRelaunchDelay = '10'
        MaxLoadingInstances = '5'; InstancesPerRow = '10'; LoadingInstanceThreshold = '10'; MaxLoadingInstancesAboveThreshold = '3'
        MaxLoadingApps = '2'
        AutoRestartHours = '0'; PostSyncDelay = '20'
        
         SkipRepairNextStart = '0'
        InstanceOpenTimeoutLimit = '2'; GameOpenTimeoutLimit = '2'; AppCrashLimit = '2'; AppAttemptFailureLimit = '2'
        PackageCheckFailuresBeforeRestart = '2'; PackageCheckRecoveryCyclesBeforeRestore = '2'; PackageCheckRetryDelay = '10'
        MaxReplacingInstances = '1'; RestoreBackupFile = ''; RecoveryMode = 'Backup'; RecoveryTemplateId = '0'; ResetInstanceCount = '20'
        MaxInstanceLaunchAttempts = '3'; LauncherRelaunchDelay = '3'; MaxServerLinkAttempts = '0'
        MonitorGame = '1'; GameCheckInterval = '5'; RobloxEndpointProxy = ''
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
    foreach ($key in @('MaxLoadingInstances', 'EmulatorsPerServerLink', 'LdPlayerOpenTimeout',   'LauncherOpenTimeout', 'GameJoinTimeout', 'GameHomeTimeout', 'AppStateRecoveryTimeout', 'CommandTimeout', 'PollInterval', 'MinCheckDelay', 'RetryDelay', 'InstanceLaunchDelay', 'InstanceRelaunchDelay', 'PostSyncDelay', 'MaxInstanceLaunchAttempts',  'LauncherRelaunchDelay', 'MaxServerLinkAttempts', 'MonitorGame', 'GameCheckInterval',  'SkipRepairNextStart','PackageCheckRetryDelay')) {
        $number = 0
        $minimum = 1
        if ($key -in @('RetryDelay', 'InstanceLaunchDelay', 'InstanceRelaunchDelay', 'PostSyncDelay', 'MaxInstanceLaunchAttempts',  'LauncherRelaunchDelay', 'MaxServerLinkAttempts', 'MonitorGame','SkipRepairNextStart')) { $minimum = 0 }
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
    foreach($key in @('InstanceOpenTimeoutLimit','GameOpenTimeoutLimit','AppCrashLimit','AppAttemptFailureLimit','MaxReplacingInstances','PackageCheckFailuresBeforeRestart','PackageCheckRecoveryCyclesBeforeRestore')){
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
    Assert-LauncherEndpointProxy ([string]$values.RobloxEndpointProxy)

    foreach($key in @('VpnPollInterval','VpnFailuresBeforeDataReplacement')){$number=0;if(-not [int]::TryParse([string]$values[$key],[ref]$number) -or $number -lt 1 -or $number -gt 86400){throw "$key must be a whole number from 1 to 86400."};$values[$key]=$number}
    foreach($key in @('PiaProtectedTimeout')){$number=0;if(-not [int]::TryParse([string]$values[$key],[ref]$number) -or $number -lt 1 -or $number -gt 86400){throw "$key must be a whole number from 1 to 86400."};$values[$key]=$number}
    $values.PiaServerGroup=([string]$values.PiaServerGroup).ToUpperInvariant();if($values.PiaServerGroup -and $values.PiaServerGroup -notmatch '^[A-Z]{2}$'){throw 'PiaServerGroup must be a cached two-letter country code.'}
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
    Assert-InstanceReplacementDirectory $root $directory;Assert-InstanceReplacementDirectory $target $root
    Assert-InstanceReplacementDirectory $legacy $legacyParent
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
                Assert-InstanceReplacementDirectory $item.FullName $legacy
                if($item.PSIsContainer){$directories.Add($item.FullName);continue}
                if($item.Name -match '^restore-\d+-[a-f0-9]{32}[.]json$'){
                    $record=ConvertFrom-Json ([IO.File]::ReadAllText($item.FullName))
                    if((Test-RestoreProcessAlive $record.WorkerPid $record.WorkerStartTicks) -or (Test-RestoreProcessAlive $record.NativePid $record.NativeStartTicks)){throw 'An existing worker still owns legacy recovery state. Stop that tool before migrating its files.'}
                }
                $relative=$item.FullName.Substring($legacy.TrimEnd('\').Length+1);$destination=Join-Path $target $relative
                Assert-InstanceReplacementDirectory $destination $target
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
    $Config=$Settings
    $listing=Invoke-Ld -Arguments @('list2')
    $selected=New-Object 'System.Collections.Generic.List[int]'
    foreach($line in ($listing -split '\r?\n')){
        $fields=$line.Split(',')
        if($fields.Count -lt 7 -or $fields[0] -notmatch '^\d+$'){continue}
        $id=0
        if(-not [int]::TryParse($fields[0],[ref]$id)){continue}
        if($Settings.ExcludedLdPlayerIds -notcontains $id -and -not $selected.Contains($id)){$selected.Add($id)}
    }
    $pending=@(Get-AllLauncherPendingReplacements $Settings)
    $reserved=@($pending|ForEach-Object{[int]$_.NewId})
    foreach($entry in $pending){if(-not $selected.Contains([int]$entry.OldId)){$selected.Add([int]$entry.OldId)}}
    return ($selected.ToArray()|Where-Object{$reserved -notcontains $_ -and (Test-LauncherServerGroupId $Settings ([int]$_))}|Sort-Object)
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
        Write-FlowStatus ('Data replacement queued: '+(Format-LauncherLogReason $Message)+'.') -Key ReplacementReason -Emulator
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
    if(-not $Emulator -and $Config.GamePackages.Count -gt 1){$prefix+="[$($Config.GamePackage)]"}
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
    $label=if($ReplacementActive -and $script:PendingRecoveryKind -ne 'AdbConnection'){'Data replacement paused'}elseif($ReplacementActive){'Instance replacement paused'}elseif($Failure.Data['InstanceInventoryUnavailable']){'Emulator list unavailable'}elseif($Failure.Data['GameStatusReadFailed']){'App status unavailable'}elseif($Failure.Data['PackageCheckUnavailable']){'Package check incomplete'}elseif($Failure.Data['RestoreRequired'] -or $Failure.Data['LdCommandTimedOut']){'Recovery pending'}elseif($script:RecoveryScope -eq 'VPN'){'VPN check failed'}elseif($script:RecoveryScope -in @('Startup','Packages')){'Setup paused'}else{'App check failed'}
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
        $paths=Get-InstanceReplacementPaths $settings
        if(-not $paths){continue}
        $path=Join-Path $paths.State "replacement-$id.json"
        if(-not [IO.File]::Exists($path)){continue}
        $pending=ConvertFrom-Json ([IO.File]::ReadAllText($path))
        if($pending.Kind -ceq 'InstanceReplacement' -and $pending.OldId -eq $id -and $pending.NewId -gt $id -and (Test-InstanceReplacementPending $pending)){
            $inventory[[int]$id]=@{Id=[int]$id;ProcessId=0;AndroidStarted=$false;ReplacementOnly=$true}
        }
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
    if ($Config.PostSyncDelay -gt 0) {
        Write-FlowStatus "Apps closed and disk synced. Closing emulator in $($Config.PostSyncDelay)s..."
        Start-Sleep -Seconds $Config.PostSyncDelay
    }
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
    if(-not @($Config.PiaLocations).Count){throw 'The selected PIA server group has no cached locations.'}
    if(-not $Force -and $script:VpnVerifiedBoot -eq $script:AppDataBootIdentity -and $script:AppDataBootIdentity -gt 0 -and $script:PiaVerifiedGroup -ceq $Config.PiaServerGroup){return}
    if(-not $script:PiaRejected){$script:PiaRejected=@{}}
    $script:RecoveryScope='VPN'
    while($true){
        try{
            if(Test-LauncherRunningGameApp){Set-LauncherPiaAssumedReady;$script:RecoveryScope='Game';return}
            if($script:PiaWaitingForLocation){$reserved=Get-LauncherPiaCandidate;$script:PiaReservedNext=@{Location=$reserved;Boot=$script:AppDataBootIdentity;Country=$Config.PiaServerGroup}}
            $name=if($script:PiaRecoveryPending){Get-LauncherPiaPendingProtected}else{$null}
            if(-not $name){
                if(-not $Config.LauncherVpnOnly -and [int]$script:VpnConnectionFailureCount -ge [int]$Config.VpnFailuresBeforeDataReplacement){Request-NoRootReplacement 'PIA reached the consecutive timeout limit.'}
                if($script:PiaRecoveryPending){Invoke-LauncherPiaRecovery}
                $name=Invoke-LauncherPiaConnection
            }
            if(-not (Test-LauncherPiaInternet)){
                Reject-LauncherPiaLocation $name
                $script:PiaRecoveryPending=$false;$script:PiaPendingProtected=$null;$script:VpnVerifiedBoot=0
                Write-FlowStatus 'VPN ping check failed. Choosing another PIA location.' -Key PiaPing -Emulator
                continue
            }
            Write-FlowStatus 'VPN connection verified: all 3 Google pings passed.' -Key PiaPing -Emulator
            Hide-LauncherPia
            $script:VpnConnectionFailureCount=0;$script:VpnVerifiedBoot=$script:AppDataBootIdentity;$script:PiaVerifiedGroup=$Config.PiaServerGroup;$script:PiaRejected=@{};$script:PiaRecoveryPending=$false;$script:PiaPendingProtected=$null;$script:PiaCaptureRetryBoot=0
            Write-FlowStatus ('PIA connected (green top bar): '+$name+'.') -Key PiaConnected -Emulator
            $script:RecoveryScope='Game';return
        }catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch [OperationCanceledException]{throw}
        catch [TimeoutException]{
            if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before PIA recovery.')}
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
            if($_.Exception.Data['PiaGameCheckUnavailable']){
                $script:PiaRecoveryBoot=$script:AppDataBootIdentity
                Invoke-LauncherPiaRecovery -GameCheck
                Wait-FlowPause ([math]::Max(1,[int]$Config.VpnPollInterval))
                continue
            }
            $script:VpnConnectionFailureCount=if($Config.LauncherVpnOnly){0}else{1+[int]$script:VpnConnectionFailureCount}
            $script:PiaRecoveryPending=$true;$script:PiaRecoveryBoot=$script:AppDataBootIdentity
            foreach($location in @($Config.PiaLocations)){if($location.Name -ceq $script:PiaSelectedLocation){$script:PiaRejected[[string]$location.Id]=$true}}
            if(@($Config.PiaLocations|Where-Object{-not $script:PiaRejected.ContainsKey([string]$_.Id)}).Count -eq 0){$script:PiaRejected=@{}}
            $message=if($Config.LauncherVpnOnly){'PIA connection timed out. Retrying: '+$_.Exception.Message}else{"PIA timeout $($script:VpnConnectionFailureCount)/$($Config.VpnFailuresBeforeDataReplacement): "+$_.Exception.Message}
            Write-FlowStatus $message -Key PiaTimeout -Emulator
        }
    }
}



function Start-SelectedEmulator {
    param($InstanceInfo=$null)
    Assert-PoolSetupTurn
    Enter-EmulatorLoadingSlot
    if($script:PendingEmulatorRestore){Invoke-PendingEmulatorRestore}
    if($script:PendingInstanceReplacement){Request-NoRootReplacement 'An instance replacement is pending.'}
    if(-not $Config.LauncherVpnOnly -and -not (Get-DiskBackupEntry $Config $InstanceIndex)){throw 'This emulator has no complete disk backup. Restart the tool to run offline preflight.'}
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
 [StructLayout(LayoutKind.Sequential)] struct MinMax {public Point Reserved,MaxSize,MaxPosition,MinTrack,MaxTrack;}
 [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)] struct MonitorInfo {public int Size;public Rect Monitor,Work;public uint Flags;[MarshalAs(UnmanagedType.ByValTStr,SizeConst=32)]public string Device;}
 [StructLayout(LayoutKind.Explicit,Size=220)] struct DisplayMode {[FieldOffset(68)]public ushort Size;[FieldOffset(76)]public int X;[FieldOffset(80)]public int Y;[FieldOffset(172)]public uint Width;[FieldOffset(176)]public uint Height;}
 public sealed class Geometry { public int Width,Height,ChromeWidth,ChromeHeight,MinWidth,MinHeight,ScalePercent; }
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
 [DllImport("user32.dll",SetLastError=true)] static extern IntPtr SendMessageTimeout(IntPtr h,uint message,IntPtr w,ref MinMax info,uint flags,uint timeout,out IntPtr result);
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
  int targetScale=Awareness(pid)==0?displayScale:100;
  var g=new Geometry {Width=width,Height=height,ChromeWidth=ConvertPixelUnits(32,displayScale,callerScale),ChromeHeight=ConvertPixelUnits(36,displayScale,callerScale),ScalePercent=displayScale};Rect inner;
  var limits=new MinMax();IntPtr ignored;
  if(SendMessageTimeout(h,0x24,IntPtr.Zero,ref limits,2,200,out ignored)!=IntPtr.Zero){g.MinWidth=ConvertPixelUnits(limits.MinTrack.X,targetScale,callerScale);g.MinHeight=ConvertPixelUnits(limits.MinTrack.Y,targetScale,callerScale);}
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
   if(!SetWindowPos(h,IntPtr.Zero,x,y,width,height,0x4000|0x0010|0x0004|0x0200)){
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
    $ordered=@($Windows|Sort-Object {[int]$_.Id});$gap=2
    $minWidth=1;$minHeight=1
    foreach($window in $ordered){$minWidth=[math]::Max($minWidth,[int]$window.MinWidth);$minHeight=[math]::Max($minHeight,[int]$window.MinHeight)}
    $fit=[int][math]::Floor(($WorkArea.Width+$gap)/[double]($minWidth+$gap))
    if($fit -lt 1){throw 'LDPlayer minimum window width is larger than the usable screen.'}
    if($Columns -gt $fit){$scaleNote=if($WorkArea.ScalePercent){" at $($WorkArea.ScalePercent)% Windows scaling"}else{''};$units=if($WorkArea.PhysicalPixels){'physical px'}else{'px'};$failure=[InvalidOperationException]::new("Cannot fit $Columns windows per row: available width is $($WorkArea.Width)$units$scaleNote; LDPlayer requires at least ${minWidth}$units per window. Maximum is $fit per row. Windows were not rearranged.");$failure.Data['LayoutCannotFit']=$true;throw $failure}
    $width=[int][math]::Floor(($WorkArea.Width-($Columns-1)*$gap)/[double]$Columns)
    $minimum=$minWidth
    foreach($window in $ordered){$minimum=[math]::Max($minimum,[int]$window.ChromeWidth+1)}
    if($width -lt $minimum){throw 'Too many instances per row for the usable screen width.'}
    $rows=[int][math]::Ceiling($ordered.Count/[double]$Columns)
    $rowSpace=[int][math]::Floor(($WorkArea.Height-($rows-1)*$gap)/[double]$rows)
    if($rowSpace -lt $minHeight){throw "These windows cannot fit without overlap: LDPlayer requires at least ${minWidth}x${minHeight} pixels per window."}
    $heightWidth=$width
    foreach($window in $ordered){
        $ratio=[double]$window.ResolutionHeight/[double]$window.ResolutionWidth
        if($ratio -le 0){throw 'An emulator resolution is unavailable for window arrangement.'}
        $heightWidth=[math]::Min($heightWidth,[int][math]::Floor(($rowSpace-$window.ChromeHeight)/$ratio+$window.ChromeWidth))
    }
    
    
    if($heightWidth -ge $minimum){$width=$heightWidth}
    $y=[int]$WorkArea.Top
    for($row=0;$row -lt $rows;$row++){
        $rowHeight=0
        for($column=0;$column -lt $Columns;$column++){
            $index=$row*$Columns+$column;if($index -ge $ordered.Count){break}
            $window=$ordered[$index]
            $height=[int][math]::Ceiling(($width-$window.ChromeWidth)*([double]$window.ResolutionHeight/$window.ResolutionWidth))+$window.ChromeHeight
            $height=[math]::Max($minHeight,$height)
            $rowHeight=[math]::Max($rowHeight,$height)
            [pscustomobject]@{Columns=$Columns;Id=[int]$window.Id;Handle=$window.Handle;ProcessId=$window.ProcessId;X=([int]$WorkArea.Left+$column*($width+$gap));Y=$y;Width=$width;Height=$height}
        }
        $y+=$rowHeight+$gap
    }
}

function Set-EmulatorHostWindowPlacement {
    param($Placement)
    return [LauncherEmulatorWindowLayout]::Move($Placement.Handle,$Placement.ProcessId,$Placement.X,$Placement.Y,$Placement.Width,$Placement.Height)
}

function Update-EmulatorWindowLayout {
    param($Settings,$State,[switch]$Force)
    if(-not $Force -and -not $Settings.WindowLayoutDirectory){return}
    $files=@(if($Settings.WindowLayoutDirectory){Get-ChildItem -LiteralPath $Settings.WindowLayoutDirectory -Filter 'loaded-*.json' -File})
    if(-not $Force -and (-not $files.Count -or [datetime]::UtcNow -lt $State.NextAttempt)){return}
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
    if(-not $Force -and -not $records.Count){return}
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
        $windows+=@{Id=$entry.Id;Handle=$entry.Handle;ProcessId=$entry.ProcessId;MinWidth=$geometry.MinWidth;MinHeight=$geometry.MinHeight;ChromeWidth=$geometry.ChromeWidth;ChromeHeight=$geometry.ChromeHeight;ResolutionWidth=$entry.ResolutionWidth;ResolutionHeight=$entry.ResolutionHeight}
    }
    $ready=@($records|Where-Object{
        $event=$_.Record
        @($entries|Where-Object{$_.Id -eq $event.Id -and $_.ProcessId -eq $event.ProcessId -and $_.AndroidStarted}).Count -and
        @($windows|Where-Object{$_.Id -eq $event.Id -and $_.ProcessId -eq $event.ProcessId}).Count
    })
    if(-not $Force -and -not $ready.Count){return}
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
    if($Settings.LauncherServerGroup){$top=[int][math]::Ceiling($included.Count/2.0);$bottom=$included.Count-$top;Write-Host "Arranged $($plan.Count)/$($included.Count) group windows: $top top, $bottom bottom."}else{        $usedColumns=if($plan.Count){[int]$plan[0].Columns}else{$columns}
        $note=if($usedColumns -ne $columns){" ($columns requested; LDPlayer minimum window size requires fewer columns)"}else{''}
        Write-Host "Arranged $($plan.Count) emulator windows, $usedColumns per row$note."}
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



function Tap-ScreenCenter {
    $sizeOutput = Invoke-Android 'shell wm size'
    $sizes = [regex]::Matches($sizeOutput, '(\d+)x(\d+)')
    if ($sizes.Count -eq 0) { throw 'Cannot read the emulator screen size.' }
    $size = $sizes[$sizes.Count - 1]
    $x = [int][math]::Floor([int]$size.Groups[1].Value / 2)
    $y = [int][math]::Floor([int]$size.Groups[2].Value / 2)
    Invoke-Android "shell input tap $x $y" | Out-Null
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

function Test-AppForeground {
    param([string]$Package)
    $activities = Invoke-Android 'shell dumpsys -t 5 activity activities'
    if ($activities -match 'DUMP TIMEOUT') { throw 'Android activity service is not responding.' }
    $pattern = '(?m)(?:mResumedActivity|ResumedActivity|topResumedActivity)\s*[:=][^\r\n]*\s' + [regex]::Escape($Package) + '/'
    return ($activities -match $pattern)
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

function Assert-MonitoredAppVisible {
    param([datetime]$Deadline=[datetime]::UtcNow.AddSeconds($Config.CommandTimeout))
    
    
    $crashed=@(Get-VisibleAppCrashPackages -Deadline $Deadline)
    if($crashed -ccontains $Config.GamePackage){return}
    if($script:AppWindowSnapshotInstance -ne $InstanceIndex -or $script:AppWindowSnapshotTicks -le 0){return}
    $age=([Diagnostics.Stopwatch]::GetTimestamp()-$script:AppWindowSnapshotTicks)/[double][Diagnostics.Stopwatch]::Frequency
    if($age -gt [math]::Max(1,$Config.GameCheckInterval)){return}
    $presentation=Convert-AppWindowsToPresentation -Windows $script:AppWindowSnapshot -Package $Config.GamePackage
    if($presentation.State -notin @('Minimized','Background')){return}
    
    
    $confirmed=Get-GameAppPresentation -Deadline $Deadline -Fresh
    if($confirmed.State -notin @('Minimized','Background')){return}
    Set-EmulatorLiveObservation -AppState Hidden -Package $Config.GamePackage
    $failure=[InvalidOperationException]::new("The floating app $($Config.GamePackage) is not visible ($($confirmed.State)). Restarting the affected app if Android responds.")
    $failure.Data['AppWindowNotVisible']=$true
    throw $failure
}

function Get-LauncherStateWithPresentation {
    param([string]$State,[datetime]$Deadline,[switch]$CachedOnly)
    if($State -notin @('Home','Joining','Unknown')){return $State}
    $maxAge=0;if($State -eq 'Home'){$maxAge=5}
    $presentation=Get-GameAppPresentation -Deadline $Deadline -MaxAgeSeconds $maxAge -CachedOnly:$CachedOnly
    if($null -eq $script:GameAppPresentation){$script:GameAppPresentation=@{}}
    $script:GameAppPresentation[$Config.GamePackage]=@{LogicalState=$State;WindowState=$presentation.State}
    if($presentation.State -in @('Minimized','Background')){return 'Minimized'}
    if($State -eq 'Home' -and $presentation.State -eq 'Unknown'){throw (New-GameStatusReadError 'Home was logged, but its window visibility could not be confirmed. No server link was sent.')}
    return $State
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

function Get-AndroidProcesses {
    param([int]$TimeoutSeconds = $Config.CommandTimeout)
    if ($script:ProcessCheckCacheTicks -gt 0) {
        $cacheAge = ([Diagnostics.Stopwatch]::GetTimestamp() - $script:ProcessCheckCacheTicks) / [double][Diagnostics.Stopwatch]::Frequency
        if ($cacheAge -lt 1) { return $script:ProcessCheckCache }
    }
    $processes = Invoke-Android 'shell ps -A -o STAT,UID,NAME' -TimeoutSeconds $TimeoutSeconds
    $entries = New-Object 'System.Collections.Generic.List[object]'
    foreach ($line in ($processes -split '\r?\n')) {
        $match = [regex]::Match($line, '^\s*(\S+)\s+(\d+)\s+(\S+)\s*$')
        if ($match.Success) {
            $entries.Add([pscustomobject]@{ State=$match.Groups[1].Value; Uid=[int]$match.Groups[2].Value; Name=$match.Groups[3].Value })
        }
    }
    $script:ProcessCheckCache = $entries.ToArray()
    $script:ProcessCheckCacheTicks = [Diagnostics.Stopwatch]::GetTimestamp()
    return $script:ProcessCheckCache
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

function New-AppPresenceReadError {
    param([string]$Message)
    $failure=New-GameStatusReadError $Message
    $failure.Data['AppPresenceUnavailable']=$true
    return $failure
}

function Get-GameAppPids {
    param([string]$Package,[datetime]$Deadline)
    if($Package -notmatch '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$'){throw 'Invalid game package.'}
    try{
        $reply=(Invoke-GameStatusCommand -Command "shell pidof $Package" -Description 'read the game process ID' -Deadline $Deadline).Trim()
        if($reply -match '^\d+(?:\s+\d+)*$'){return $reply}
    }catch [InvalidOperationException]{
        if($_.Exception.Data['GameStatusDeadlineApproaching']){throw}
    }
    
    
    $command='shell sh -c ''echo LAUNCHER_PROC_BEGIN; ps -A -o PID,NAME; r=$?; echo LAUNCHER_PROC_STATUS:$r; echo LAUNCHER_PROC_END'''
    try{$raw=Invoke-GameStatusCommand -Command $command -Description 'confirm whether the game process exists' -Deadline $Deadline}
    catch [InvalidOperationException]{$_.Exception.Data['AppPresenceUnavailable']=$true;throw}
    $lines=@($raw -split '\r?\n'|ForEach-Object{$_.Trim()}|Where-Object{$_})
    if($lines.Count -lt 5 -or $lines[0] -cne 'LAUNCHER_PROC_BEGIN' -or $lines[-1] -cne 'LAUNCHER_PROC_END' -or $lines[-2] -cne 'LAUNCHER_PROC_STATUS:0'){
        throw (New-AppPresenceReadError 'Android process inventory was incomplete; the app was not assumed closed.')
    }
    $pids=New-Object 'System.Collections.Generic.List[string]';$systemSeen=$false
    foreach($line in $lines[1..($lines.Count-3)]){
        if($line -match '^PID\s+NAME$'){continue}
        if($line -notmatch '^(\d+)\s+(.+?)\s*$'){throw (New-AppPresenceReadError 'Android process inventory was malformed; the app was not assumed closed.')}
        if($Matches[2] -ceq 'system_server'){$systemSeen=$true}
        if($Matches[2] -ceq $Package){$pids.Add($Matches[1])}
    }
    if(-not $systemSeen){throw (New-AppPresenceReadError 'Android process inventory did not confirm system_server; the app was not assumed closed.')}
    return $pids.ToArray() -join ' '
}

function Test-AppRunning {
    param([string]$Package)
    $pids = Get-GameAppPids -Package $Package -Deadline ([datetime]::UtcNow.AddSeconds($Config.CommandTimeout))
    return ($pids -match '^\d+(?:\s+\d+)*$')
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
    if($BootIdentity -gt 0 -and $script:AppCrashBoot -ne $BootIdentity){Reset-AppCrashTracking;$script:AppCrashBoot=$BootIdentity}
}

function Reset-JoinedAppCrashCount {
    param([string]$Package=$Config.GamePackage)
    if($script:PendingInstanceReplacement -or $script:PendingEmulatorRestore -or $script:AppAttemptReplacementPending -ceq $Package -or $script:AppCrashRestartPending -ceq $Package){return}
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

function New-AppCrashError {
    param([string]$Package)
    if($script:AppCrashRestartPending){$Package=[string]$script:AppCrashRestartPending}
    Set-EmulatorLiveObservation -AppState Crashed -Package $Package
    $failure=[InvalidOperationException]::new("Android crash dialog is visible for $Package.")
    $failure.Data['GamePackage']=$Package;$failure.Data['AppCrashDialog']=$true
    if($script:AppCrashRestartPending){$failure.Data['AppCrashRestartRequired']=$true}
    return $failure
}







function Get-VisibleAppCrashPackages {
    param([datetime]$Deadline=[datetime]::UtcNow.AddSeconds($Config.CommandTimeout))
    Sync-AppCrashBoot -BootIdentity ([long]$script:CurrentEmulatorInstance.ProcessId)
    $ttl=[math]::Max(1,[int]$Config.GameCheckInterval)
    if ($script:AppCrashWindowCacheTicks -gt 0 -and $script:AppCrashWindowCacheInstance -eq $InstanceIndex) {
        $age=([Diagnostics.Stopwatch]::GetTimestamp()-$script:AppCrashWindowCacheTicks)/[double][Diagnostics.Stopwatch]::Frequency
        if ($age -lt $ttl) { return $script:AppCrashWindowCache }
    }
    $packages=@()
    try {
        $windows=Invoke-Android 'shell dumpsys -t 5 window windows' -TimeoutSeconds ([math]::Min(6,(Get-CommandBudget $Deadline)))
        if ($windows -notmatch 'WINDOW MANAGER WINDOWS|mCurrentFocus=' -or $windows -match 'DUMP TIMEOUT') { throw 'Android window state is unavailable.' }
        $script:AppWindowSnapshot=$windows;$script:AppWindowSnapshotInstance=$InstanceIndex;$script:AppWindowSnapshotTicks=[Diagnostics.Stopwatch]::GetTimestamp()
        if (Get-FocusedAndroidAnrOwner -Windows $windows) { $null=Invoke-AndroidAnrWait -Windows $windows -Deadline $Deadline }
        $packages=@(Get-AppCrashPackagesFromWindows -Windows $windows -Packages $Config.GamePackages)
        Update-AppCrashObservations -Packages $packages
        $script:AppCrashProbeUnavailable=$false
    }
    catch [System.Management.Automation.PipelineStoppedException] { throw }
    catch [OperationCanceledException] { throw }
    catch {
        if (-not $script:AppCrashProbeUnavailable) { Write-FlowStatus 'Crash check unavailable. Will retry.' }
        $script:AppCrashProbeUnavailable=$true
    }
    $script:AppCrashWindowCache=$packages
    $script:AppCrashWindowCacheInstance=$InstanceIndex
    $script:AppCrashWindowCacheTicks=[Diagnostics.Stopwatch]::GetTimestamp()
    return $packages
}



function Get-LauncherSessionState {
    param([datetime]$Deadline=[datetime]::UtcNow.AddSeconds($Config.CommandTimeout),[switch]$RequireReady,[switch]$CheckStartupConnection)
    Assert-HybridRecoveryPrecedence
    try{$windows=Get-HybridWindowSnapshot -Deadline $Deadline}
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

function Test-GameConnectionErrorDialog {
    param([datetime]$Deadline)
    $now=[datetime]::UtcNow
    $package=$Config.GamePackage
    
    
    if ($null -eq $script:NextGameConnectionDialogProbe) { $script:NextGameConnectionDialogProbe=@{} }
    if ($now -lt $script:NextGameConnectionDialogProbe[$package]) { return $false }
    $probeDeadline=$now.AddSeconds([math]::Min(12,$Config.CommandTimeout))
    if ($probeDeadline -gt $Deadline) { $probeDeadline=$Deadline }
    if (($probeDeadline-$now).TotalSeconds -lt 3) { return $false }
    $script:NextGameConnectionDialogProbe[$package]=$now.AddSeconds([math]::Max(1,$Config.GameCheckInterval))
    try { $screen=Get-ScreenXml -Deadline $probeDeadline -SkipAnr }
    catch [System.Management.Automation.PipelineStoppedException] { throw }
    catch [OperationCanceledException] { throw }
    catch { return $false }
    if ($null -eq $screen) { return $false }

    $labels=foreach ($node in $screen.SelectNodes('//node')) {
        if ($node.GetAttribute('package') -cne $package -or $node.GetAttribute('visible-to-user') -eq 'false') { continue }
        $label=$node.GetAttribute('text')
        $description=$node.GetAttribute('content-desc')
        if ($label) { $label }
        if ($description -and $description -cne $label) { $description }
    }
    $dialogText=($labels -join ' ') -replace '\s+',' '
    return ($dialogText -match '\bConnection Error\b' -and
            $dialogText -match '\bthere was a problem reaching our servers\b' -and
            $dialogText -match '\bRetry\b')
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
    $androidLink = $Config.ServerLink.Replace("'", '%27')
    $attempt = 0
    while ($true) {
        Enter-EmulatorLoadingSlot
        $attempt++
        Write-FlowStatus "Sending server link (attempt $attempt)..."
        
        
        if ($null -ne $script:NextGameConnectionDialogProbe) {
            $script:NextGameConnectionDialogProbe.Remove($Config.GamePackage)
        }
        $commandTimedOut = $false
        try {
            
            if ($null -eq $script:GameLinkSentAt) { $script:GameLinkSentAt=@{} }
            $script:GameLinkSentAt[$Config.GamePackage]=[datetime]::UtcNow
            $result = Invoke-Android "shell am start -W -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -d '$androidLink' -p $($Config.GamePackage)"
        }
        catch [TimeoutException] {
            $commandTimedOut = $true
            $result = $_.Exception.Message
        }
        if (-not $commandTimedOut -and $result -match '(?im)^\s*Status:\s*ok\s*$' -and $result -notmatch '(?i)(Error:|Error type|Exception|unable to resolve)') {
            Write-FlowStatus 'Server link sent. Waiting for the game.'
            return 'LinkOpened'
        }
        if (-not $commandTimedOut -and $result -notmatch '(?im)^\s*Status:\s*timeout\s*$') {
            throw ('Android did not confirm that the server link opened: ' + $result)
        }
        $session = Wait-LauncherSessionState -Seconds $Config.LauncherOpenTimeout
        if ($session -eq 'InGame') {
            Write-FlowStatus 'Android timed out, but launcher is already in a game. Preserving the session.'
            return 'AlreadyInGame'
        }
        if ($session -eq 'Joining') {
            Write-FlowStatus 'Android timed out, but launcher is already joining a game. Skipping a duplicate link.'
            return 'AlreadyJoining'
        }
        if ($session -eq 'Blocked') { throw 'Launcher reported an account/access/kick error. Automatic rejoining was stopped.' }
        if ($session -notin @('Home','Disconnected')) { throw 'Launcher game state could not be read after the timeout. The app was left open to avoid interrupting a possible game.' }
        Register-FlowStageTimeout -Stage Game
        if ($Config.MaxServerLinkAttempts -gt 0 -and $attempt -ge $Config.MaxServerLinkAttempts) {
            throw "Server link timed out after $attempt attempts."
        }
        Write-FlowStatus 'Server link timed out. Confirming the VPN before reopening the game app...'
        Ensure-SessionVpn
        Write-FlowStatus "VPN connected. Closing $($Config.GamePackage), then reopening and retrying..."
        Invoke-Ld -Arguments @('killapp', '--index', "$InstanceIndex", '--packagename', $Config.GamePackage) | Out-Null
        Start-Sleep -Seconds $Config.LauncherRelaunchDelay
        Clear-GameHomeLinkTimer
        Invoke-Ld -Arguments @('runapp', '--index', "$InstanceIndex", '--packagename', $Config.GamePackage) | Out-Null
        if (-not (Wait-AppForeground -Package $Config.GamePackage -Seconds $Config.LauncherOpenTimeout)) {
            Register-FlowStageTimeout -Stage Game
            throw "$($Config.GamePackage) did not reopen within $($Config.LauncherOpenTimeout) seconds after the server-link timeout."
        }
        $session = Wait-LauncherSessionState -Seconds $Config.LauncherOpenTimeout
        if ($session -eq 'InGame') {
            Write-FlowStatus 'Launcher reopened into a game. Skipping another server link.'
            return 'AlreadyInGame'
        }
        if ($session -eq 'Joining') {
            Write-FlowStatus 'Launcher is already joining after reopening. Skipping another server link.'
            return 'AlreadyJoining'
        }
        if ($session -ne 'Home') { throw 'Launcher reopened, but its Home/game state could not be confirmed. No duplicate link was sent.' }
    }
}

function Restart-DisconnectedLauncher {
    param([string]$Reason = 'Network disconnect confirmed')
    Ensure-SessionVpn
    Write-FlowStatus "$Reason. Closing and reopening $($Config.GamePackage)..."
    Invoke-Ld -Arguments @('killapp','--index',"$InstanceIndex",'--packagename',$Config.GamePackage) | Out-Null
    Start-Sleep -Seconds $Config.LauncherRelaunchDelay
    Clear-GameHomeLinkTimer
    Invoke-Ld -Arguments @('runapp','--index',"$InstanceIndex",'--packagename',$Config.GamePackage) | Out-Null
    if (-not (Wait-AppForeground -Package $Config.GamePackage -Seconds $Config.LauncherOpenTimeout)) {
        Register-FlowStageTimeout -Stage Game
        throw 'Launcher did not reopen within the configured opening timeout.'
    }
    $state = Wait-LauncherSessionState -Seconds $Config.LauncherOpenTimeout
    if ($state -eq 'InGame') { return 'AlreadyInGame' }
    if ($state -eq 'Joining') { return 'AlreadyJoining' }
    if ($state -eq 'Blocked') { throw 'Launcher reported an account/access/kick error. Automatic rejoining was stopped.' }
    if ($state -notin @('Home','Disconnected')) { throw 'Launcher reopened, but its game state could not be read. No link was sent.' }
    return (Open-ServerLinkWithRetry)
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











function Protect-AppDataFile {
    param([string]$Path)
    $file=[IO.FileInfo]::new($Path)
    $section=[Security.AccessControl.AccessControlSections]::Access
    if($PSVersionTable.PSVersion.Major -ge 6){$security=[IO.FileSystemAclExtensions]::GetAccessControl($file,$section)}
    else{$security=$file.GetAccessControl($section)}
    $user=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $security.SetSecurityDescriptorSddlForm("D:P(A;;FA;;;$user)(A;;FA;;;SY)(A;;FA;;;BA)",$section)
    
    if($PSVersionTable.PSVersion.Major -ge 6){[IO.FileSystemAclExtensions]::SetAccessControl($file,$security)}
    else{$file.SetAccessControl($security)}
}



function Get-GameAppDataRoot {param($Settings=$Config)return (Get-DiskBackupRoot $Settings)}



function Initialize-GameAppDataStore {
    $null=Initialize-LauncherPiaGroups $Config -RequireSelection -CachedOnly
    if($Config.LauncherVpnOnly){Apply-LauncherGlobalLdConfig;Write-Host 'VPN-only launch: game backup/account checks are skipped.';return}
    Assert-LauncherSdBackupsReady $Config
    Apply-LauncherGlobalLdConfig
    $recoveryPaths=Get-InstanceReplacementPaths $Config
    if($recoveryPaths -and [IO.Directory]::Exists($recoveryPaths.State)){
        foreach($pendingFile in @(Get-ChildItem -LiteralPath $recoveryPaths.State -Filter 'data-replacement-*.json' -File)){
            if($pendingFile.Name -match '^data-replacement-(\d+)[.]json$' -and $Config.ExcludedLdPlayerIds -notcontains [int]$Matches[1]){
                if(Read-PendingDataReplacement $Config ([int]$Matches[1])){Write-Host 'A data replacement is pending. Resuming its saved transaction before checking for new backups.';return}
            }
        }
    }
    if(@(Get-PendingInstanceReplacements $Config).Count){Write-Host 'An instance replacement is pending. Resuming its saved backup transaction before checking for new backups.';return}
    $inventory=Get-BootInventory $Config
    $ids=@($inventory.Keys|Where-Object{[int]$_ -gt 0 -and $Config.ExcludedLdPlayerIds -notcontains [int]$_ -and (Test-LauncherServerGroupId $Config ([int]$_))}|Sort-Object {[int]$_})
    $missing=@($ids|Where-Object{-not (Get-DiskBackupEntry $Config ([int]$_))})
    if(-not $missing.Count){Write-Host 'Emulator backups verified. Root OFF.';return}
    if($Config.LauncherServerGroup){Assert-AllBackupEmulatorsClosed}
    Write-Host 'New backups are needed. Closing all instances before offline package and account validation...'
    foreach($id in @($inventory.Keys|Sort-Object {[int]$_})){
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before closing the next emulator for backup.')}
        $InstanceIndex=[int]$id
        $entry=$inventory[$id]
        if($entry.ProcessId -gt 0 -or $entry.AndroidStarted -or $entry.UiProcessId -gt 0 -or $entry.VmProcessId -gt 0){
            try{Close-NoRootManagedInstance}catch{Write-Host "LDPlayer $id did not close cleanly. Final force close will check its remaining processes."}
        }
    }
    $directory=(Get-LauncherConfigRoot $Config.ConfigFilePath)
    if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before the backup force-close pass.')}
    $result=Invoke-LauncherForceCloseProcesses $directory
    if(@($result.Remaining).Count){throw 'Force close did not finish. No backup was started.'}
    Assert-AllBackupEmulatorsClosed
    $prepared=@{};$issues=New-Object 'System.Collections.Generic.List[string]'
    foreach($id in $ids){
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before offline package and account validation.')}
        Assert-AllBackupEmulatorsClosed
        $old=Join-Path $Config.LdPlayerInstallPath "vms\leidian$id"
        $sources=@{'data.vmdk'=(Join-Path $old 'data.vmdk');'sdcard.vmdk'=(Join-Path $old 'sdcard.vmdk');'leidian.config'=(Join-Path $Config.LdPlayerInstallPath "vms\config\leidian$id.config")}
        try{
            $sources['leidian.vbox']=Get-ClosedInstanceVmSource $Config ([int]$id)
            foreach($source in $sources.Values){Assert-InstanceReplacementDirectory $source (Join-Path $Config.LdPlayerInstallPath 'vms');if(-not [IO.File]::Exists($source)){throw 'A required emulator file is missing.'}}
            $accounts=Read-OfflineBackupAccounts $sources['data.vmdk'] $Config.GamePackages $Config.RestoreStateDirectory
            foreach($problem in @($accounts.PackageIssues)){$issues.Add("LDPlayer $id / $problem")}
            foreach($package in $Config.GamePackages){if($accounts[$package].Missing.Count){$issues.Add("LDPlayer $id / $package : "+($accounts[$package].Missing -join ', '))}}
            $prepared[[int]$id]=@{Sources=$sources;Accounts=$accounts;Stamps=@(foreach($name in $sources.Keys){$file=Get-Item -LiteralPath $sources[$name];@{Name=$name;Length=$file.Length;Ticks=$file.LastWriteTimeUtc.Ticks}})}
        }catch{$issues.Add("LDPlayer $id : offline package/account files could not be read.")}
    }
    if($issues.Count){Set-DiskBackupNotice $issues.ToArray();throw ('Backup preflight failed; no new backups were created. '+($issues -join '; '))}
    foreach($id in $missing){
        Assert-AllBackupEmulatorsClosed
        $entry=$prepared[[int]$id]
        foreach($stamp in $entry.Stamps){$file=Get-Item -LiteralPath $entry.Sources[$stamp.Name];if($file.Length -ne $stamp.Length -or $file.LastWriteTimeUtc.Ticks -ne $stamp.Ticks){throw 'An emulator file changed after account validation. Backup was postponed.'}}
        Save-OfflineEmulatorBackup $Config ([int]$id) $entry.Sources $entry.Accounts
    }
    $warning=Join-Path $directory 'backup-warning.json';if([IO.File]::Exists($warning)){[IO.File]::Delete($warning)}
    Write-Host 'Offline emulator backups are ready. Root stays OFF; no app-data maintenance boot is needed.'
}











































function Move-GameAppDataIdentity {
    param($Settings,$Journal)
    $root=Get-DiskBackupRoot $Settings;$old=Join-Path $root "$($Journal.OldId)";$new=Join-Path $root "$($Journal.NewId)"
    foreach($path in @($old,$new)){Assert-InstanceReplacementDirectory $path $root}
    if([IO.Directory]::Exists($old) -and [IO.Directory]::Exists($new)){throw 'Both old and new backup identities exist. Neither backup was overwritten.'}
    if([IO.Directory]::Exists($old)){
        $entry=Get-DiskBackupEntry $Settings $Journal.OldId
        if(-not $entry){throw 'The replacement backup is incomplete. Old emulator files were kept.'}
        Write-TemplateStageManifest (Join-Path $old 'handoff.json') @{OldId=$Journal.OldId;NewId=$Journal.NewId;Token=$Journal.Token}
        [IO.Directory]::Move($old,$new)
    }
    $marker=Join-Path $new 'handoff.json'
    if(-not [IO.File]::Exists($marker)){throw 'The replacement backup handoff receipt is missing.'}
    $receipt=ConvertFrom-Json ([IO.File]::ReadAllText($marker))
    if($receipt.Token -cne $Journal.Token -or $receipt.OldId -ne $Journal.OldId -or $receipt.NewId -ne $Journal.NewId){throw 'Another replacement owns the saved backup identity.'}
    $path=Join-Path $new 'manifest.json';$manifest=ConvertFrom-Json ([IO.File]::ReadAllText($path))
    if($manifest.OwnerId -notin @($Journal.OldId,$Journal.NewId)){throw 'Backup ownership does not match the replacement.'}
    $manifest.OwnerId=[int]$Journal.NewId;Write-TemplateStageManifest $path $manifest
    $Journal|Add-Member NoteProperty BackupDirectory $new -Force
    foreach($package in $Settings.GamePackages){
        $accountPath=Join-Path $new "$package\account.json"
        $account=ConvertFrom-Json ([IO.File]::ReadAllText($accountPath));$account.emulatorId=[int]$Journal.NewId;Write-TemplateStageManifest $accountPath $account
    }
    $null=Get-DiskBackupEntry $Settings $Journal.NewId
    Write-FlowStatus "Backup moved: $($Journal.OldId) -> $($Journal.NewId)."
}



function Save-LoadedEmulatorAppData {param([int]$BootIdentity,[switch]$Force)return $true}






function Prepare-GameAppDataForOpening {param([string]$Package)if(Get-NoRootRootMode){throw 'App launches are blocked while root is enabled.'}}































function Get-InstanceReplacementPaths {
    param($Settings)
    $directory=''
    if($Settings.ConfigFilePath){$directory=(Get-LauncherConfigRoot $Settings.ConfigFilePath)}
    elseif($Settings.ConfigFilePath){$directory=(Get-LauncherConfigRoot $Settings.ConfigFilePath)}
    if(-not $directory){return $null}
    $state=if($Settings.RestoreStateDirectory){Join-Path $Settings.RestoreStateDirectory 'instance-replacements'}else{Join-Path $directory '.instance-replacement-state'}
    return @{History=(Join-Path $directory 'instance-replacements.json');State=$state}
}

function Read-InstanceReplacementHistory {
    param($Settings)
    $paths=Get-InstanceReplacementPaths $Settings;$map=@{}
    if(-not $paths -or -not [IO.File]::Exists($paths.History)){return $map}
    $document=ConvertFrom-Json ([IO.File]::ReadAllText($paths.History))
    if($document.Version -ne 1 -or -not $document.Origins){throw 'Instance replacement history is invalid. Server assignments were left unchanged.'}
    foreach($entry in $document.Origins.PSObject.Properties){
        $old=0
        if($entry.Name -notmatch '^\d+$' -or -not [int]::TryParse([string]$entry.Value,[ref]$old) -or $old -lt 0 -or [int]$entry.Name -le $old){throw 'Instance replacement history contains an invalid ID mapping.'}
        $map[$entry.Name]=$old
    }
    return $map
}

function Get-InstanceReplacementOrigin {
    param([int]$Id,[hashtable]$History)
    $current=$Id
    while($History.ContainsKey([string]$current)){$current=[int]$History[[string]$current]}
    return $current
}

function Get-PendingInstanceReplacements {
    param($Settings)
    return @(Get-AllLauncherPendingReplacements $Settings|Where-Object{Test-LauncherServerGroupId $Settings ([int]$_.OldId)})
}

function New-InstanceReplacementSuccessorIndex {
    param($History)
    $index=@{}
    foreach($key in $History.Keys){$old=[int]$History[$key];if(-not $index.ContainsKey($old)){$index[$old]=@()};$index[$old]+=[int]$key}
    return $index
}

function Get-InstanceReplacementSuccessor {
    param($Settings,$Journal,$History=$null,$Successors=$null)
    if($null -eq $History){$History=Read-InstanceReplacementHistory $Settings}
    if($null -eq $Successors){$Successors=New-InstanceReplacementSuccessorIndex $History}
    $chain=New-Object 'System.Collections.Generic.List[int]';$chain.Add([int]$Journal.OldId);$chain.Add([int]$Journal.NewId)
    $current=[int]$Journal.NewId
    while($true){
        $next=if($Successors.ContainsKey($current)){@($Successors[$current])}else{@()}
        if(-not $next.Count){break}
        $paths=Get-InstanceReplacementPaths $Settings;$path=Join-Path $paths.State "replacement-$current.json"
        if([IO.File]::Exists($path)){
            $successor=ConvertFrom-Json ([IO.File]::ReadAllText($path))
            if($successor.OldId -eq $current -and $next -contains [int]$successor.NewId){$next=@([int]$successor.NewId)}
        }
        if($next.Count -ne 1 -or $next[0] -le $current -or $chain.Contains($next[0])){throw 'Replacement history has an ambiguous successor. Surviving instances were left untouched.'}
        $current=$next[0];$chain.Add($current)
    }
    return @{CurrentId=$current;Chain=$chain.ToArray();Superseded=($current -ne [int]$Journal.NewId)}
}

function Complete-SupersededInstanceReplacement {
    param($Settings,$Journal,[string]$JournalPath,$Successor)
    $history=Read-InstanceReplacementHistory $Settings
    if(-not $history.ContainsKey([string]$Journal.NewId) -or $history[[string]$Journal.NewId] -ne $Journal.OldId){throw 'The older replacement was not recorded as installed. Its source was kept.'}
    $current=Get-RestoreTargetInfo -Id $Successor.CurrentId
    if($current.Name -cne "LDPlayer-$($Successor.CurrentId)"){throw 'The current successor does not match replacement history. Source cleanup will retry.'}
    $vms=Join-Path $Settings.LdPlayerInstallPath 'vms';$currentRoot=Join-Path $vms "leidian$($Successor.CurrentId)"
    foreach($path in @((Join-Path $currentRoot 'data.vmdk'),(Join-Path $currentRoot 'sdcard.vmdk'),(Join-Path $vms "config\leidian$($Successor.CurrentId).config"))){Assert-InstanceReplacementDirectory $path $vms;if(-not [IO.File]::Exists($path) -or (Get-Item -LiteralPath $path).Length -le 0){throw 'The newest replacement files are unavailable. Older source cleanup will retry without recreating intermediate IDs.'}}
    $ownerPath=Join-Path $currentRoot '.joiner-replacement-owner.json'
    if([IO.File]::Exists($ownerPath)){
        $owner=ConvertFrom-Json ([IO.File]::ReadAllText($ownerPath))
        if($owner.NewId -ne $Successor.CurrentId -or $owner.OldId -ne $Successor.Chain[-2]){throw 'The current successor ownership does not match its replacement chain.'}
    }
    Assert-MovedInstanceSourceClosed $Settings $Journal.OldId
    Set-InstanceReplacementStep $Journal $JournalPath "Removing old ID $($Journal.OldId) files; current replacement is ID $($Successor.CurrentId)"
    $old=Join-Path $vms "leidian$($Journal.OldId)";$oldConfig=Join-Path $vms "config\leidian$($Journal.OldId).config"
    foreach($path in @($old,$oldConfig)){Assert-InstanceReplacementDirectory $path $vms}
    Remove-ReplacedInstanceNative $Settings $Journal $JournalPath
    $values=Read-LauncherUiConfig $Settings.ConfigFilePath
    $excluded=@(@($values.ExcludedLdPlayerIds -split ','|Where-Object{$_ -match '^\d+$'}|ForEach-Object{[int]$_})+@([int]$Journal.OldId)|Sort-Object -Unique)
    Set-LauncherConfigValues $Settings.ConfigFilePath @{ExcludedLdPlayerIds=($excluded -join ',')} -Automatic
    $Journal|Add-Member NoteProperty SourceDeleted $true -Force;$Journal|Add-Member NoteProperty OldDataDeleted $true -Force
    $Journal|Add-Member NoteProperty SupersededBy ([int]$Successor.CurrentId) -Force;$Journal|Add-Member NoteProperty DeferredSourceCleanup $null -Force
    $Journal|Add-Member NoteProperty LastError $null -Force;$Journal|Add-Member NoteProperty Version 2 -Force
    $Journal.Phase='Completed';$Journal|Add-Member NoteProperty Step 'Completed; continued under a newer replacement ID' -Force
    Write-TemplateStageManifest $JournalPath $Journal
    Write-FlowStatus "Older replacement $($Successor.Chain -join ' -> ') finalized. Only old ID $($Journal.OldId) files/worker were removed; the current emulator was left running."
}

function Test-InstanceReplacementPending {
    param($Journal)
    if($Journal.Phase -eq 'Completed'){return $false}
    if($Journal.Phase -eq 'Ready'){return ([int]$Journal.Version -ge 2 -or [bool]$Journal.DeferredSourceCleanup)}
    return $true
}

function Set-InstanceReplacementStep {
    param($Journal,[string]$JournalPath,[string]$Step)
    if($Journal.Step -ceq $Step -and -not $Journal.LastError){return}
    $Journal|Add-Member NoteProperty Step $Step -Force
    $Journal|Add-Member NoteProperty LastError $null -Force
    Write-TemplateStageManifest $JournalPath $Journal
    Write-FlowStatus "Replacement $($Journal.OldId) -> $($Journal.NewId): $Step." -Key ('ReplacementStep|'+$Journal.Token) -Emulator
}

function Write-ReplacementTextFile {
    param([string]$Path,[string]$Text,[string]$Parent)
    Assert-InstanceReplacementDirectory $Path $Parent
    if([IO.File]::Exists($Path) -and [IO.File]::ReadAllText($Path) -ceq $Text){return}
    $temp=$Path+'.write.tmp';Assert-InstanceReplacementDirectory $temp $Parent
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

function Test-ReplacementDiskFile {
    param([string]$Path,[long]$Length,[string[]]$Uuids)
    try{return ([IO.File]::Exists($Path) -and (Get-Item -LiteralPath $Path).Length -eq $Length -and (Get-TemplateDiskDescriptor $Path).Uuid -in $Uuids)}catch{return $false}
}

function Copy-ReplacementDiskFile {
    param([string]$Source,[string]$Target,[long]$Length,[string]$SourceUuid,[string]$TargetUuid,[string]$Parent)
    foreach($path in @($Source,$Target)){Assert-InstanceReplacementDirectory $path $Parent}
    
    
    if(Test-ReplacementDiskFile $Target $Length @($SourceUuid,$TargetUuid)){return}
    if(-not (Test-ReplacementDiskFile $Source $Length @($SourceUuid))){throw "Replacement source disk is missing or changed: $Source. Retrying this step with the same ID; surviving files were kept."}
    $temporary=$Target+'.copy.tmp';Assert-InstanceReplacementDirectory $temporary $Parent
    $sourceLock=[IO.File]::Open($Source,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    try{
        if([IO.File]::Exists($temporary)){[IO.File]::Delete($temporary)}
        [IO.File]::Copy($Source,$temporary,$false)
        if(-not (Test-ReplacementDiskFile $temporary $Length @($SourceUuid))){throw 'Replacement disk copy did not verify. Its source was kept.'}
        Flush-ReplacementFile $temporary
        if([IO.File]::Exists($Target)){[IO.File]::Replace($temporary,$Target,[NullString]::Value)}else{[IO.File]::Move($temporary,$Target)}
    }finally{$sourceLock.Dispose()}
}

function Get-NextInstanceReplacementId {
    param($Settings)
    $Config=$Settings
    $inventory=Get-BootInventory $Settings
    $highest=[int](($inventory.Keys|Measure-Object -Maximum).Maximum)
    $vms=Join-Path $Settings.LdPlayerInstallPath 'vms'
    foreach($item in @(Get-ChildItem -LiteralPath $vms -Directory)){
        if($item.Name -match '^(?:leidian|\.codex-template-|\.joiner-replacement-)(\d+)(?:-|$)'){$highest=[math]::Max($highest,[int]$Matches[1])}
    }
    foreach($item in @(Get-ChildItem -LiteralPath (Join-Path $vms 'config') -Filter 'leidian*.config' -File)){
        if($item.Name -match '^leidian(\d+)\.config$'){$highest=[math]::Max($highest,[int]$Matches[1])}
    }
    foreach($pending in @(Get-AllLauncherPendingReplacements $Settings)){$highest=[math]::Max($highest,[int]$pending.NewId)}
    foreach($id in @($Settings.LdPlayerIds)+@((Read-InstanceReplacementHistory $Settings).Keys)){$highest=[math]::Max($highest,[int]$id)}
    
    
    $appDataRoot=Get-GameAppDataRoot $Settings
    if([IO.Directory]::Exists($appDataRoot)){
        foreach($entry in @(Get-ChildItem -LiteralPath $appDataRoot -Directory)){
            if($entry.Name -match '^\d+$'){$highest=[math]::Max($highest,[int]$entry.Name)}
        }
    }
    if($highest -ge [int]::MaxValue){throw 'No further emulator index can be allocated.'}
    return $highest+1
}

function Assert-InstanceReplacementDirectory {
    param([string]$Path,[string]$Parent)
    $full=[IO.Path]::GetFullPath($Path);$root=[IO.Path]::GetFullPath($Parent).TrimEnd('\')+'\'
    if(-not $full.StartsWith($root,[StringComparison]::OrdinalIgnoreCase)){throw 'Replacement path is outside its expected directory.'}
    $current=$full
    while($current -and ($current.StartsWith($root,[StringComparison]::OrdinalIgnoreCase) -or $current -ieq $root.TrimEnd('\'))){
        if((Test-Path -LiteralPath $current) -and ((Get-Item -LiteralPath $current).Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Instance replacement does not follow redirected directories or files.'}
        $current=[IO.Path]::GetDirectoryName($current)
    }
}

function Restore-ReassignedAppDataMigration {
    param($Settings,$Journal,[int]$PreviousId)
    $root=Get-GameAppDataRoot $Settings;$from=Join-Path $root "$PreviousId";$to=Join-Path $root "$($Journal.OldId)"
    foreach($path in @($from,$to)){Assert-InstanceReplacementDirectory $path $root}
    $marker=Join-Path $from 'handoff.json'
    if([IO.File]::Exists($marker) -and (ConvertFrom-Json ([IO.File]::ReadAllText($marker))).Token -ceq $Journal.Token){
        if([IO.Directory]::Exists($to)){throw 'Both source and reassigned app-data folders exist. Neither was overwritten.'}
                [IO.Directory]::Move($from,$to)
        $path=Join-Path $to 'manifest.json';$entry=ConvertFrom-Json ([IO.File]::ReadAllText($path));$entry.OwnerId=[int]$Journal.OldId;Write-TemplateStageManifest $path $entry
        foreach($package in $Settings.GamePackages){$accountPath=Join-Path $to "$package\account.json";$account=ConvertFrom-Json ([IO.File]::ReadAllText($accountPath));$account.emulatorId=[int]$Journal.OldId;Write-TemplateStageManifest $accountPath $account}
        $Journal|Add-Member NoteProperty BackupDirectory $to -Force
    }
}

function Resolve-InstanceReplacementIdConflict {
    param($Settings,$Journal,[string]$JournalPath)
    $Config=$Settings;$history=Read-InstanceReplacementHistory $Settings
    $conflict=$history.ContainsKey([string]$Journal.NewId) -and [int]$history[[string]$Journal.NewId] -ne [int]$Journal.OldId
    $savedRoot=Get-GameAppDataRoot $Settings;$savedTarget=Join-Path $savedRoot "$($Journal.NewId)"
    if([IO.Directory]::Exists($savedTarget)){
        $marker=Join-Path $savedTarget 'handoff.json'
        if(-not [IO.File]::Exists($marker) -or (ConvertFrom-Json ([IO.File]::ReadAllText($marker))).Token -cne $Journal.Token){
            $recordedOwner=$history.ContainsKey([string]$Journal.NewId) -and $history[[string]$Journal.NewId] -eq $Journal.OldId -and $Journal.Phase -in @('Installed','Ready','Completed')
            if($recordedOwner -and -not [IO.File]::Exists($marker)){
                $savedOld=Join-Path $savedRoot "$($Journal.OldId)"
                if([IO.Directory]::Exists($savedOld)){throw 'Saved app data exists under both IDs of an already installed replacement. Both were kept; the running emulator will not be reassigned.'}
                $snapshots=@(Get-GameAppDataTransferInventory $Settings $Journal.NewId)
                Write-TemplateStageManifest $marker @{Token=$Journal.Token;OldId=$Journal.OldId;NewId=$Journal.NewId;Snapshots=$snapshots}
            }else{$conflict=$true}
        }
    }
    $rehome=$Journal.IdReassignment
    if($rehome -and $rehome.Phase -eq 'Completed'){$rehome=$null}
    if(-not $conflict -and -not $rehome -and $Settings.LdPlayerIds -notcontains [int]$Journal.NewId){return}
    $vms=Join-Path $Settings.LdPlayerInstallPath 'vms'
    if(-not $rehome){
        $from=[int]$Journal.NewId;$to=Get-NextInstanceReplacementId $Settings
        $fromRoot=Join-Path $vms "leidian$from";$fromStage=$Journal.Stage
        $expected=Join-Path $vms ".joiner-replacement-$from-$($Journal.Token)"
        if([IO.Path]::GetFullPath($fromStage) -ine [IO.Path]::GetFullPath($expected)){throw 'The conflicted staging directory does not match its transaction.'}
        $dataTo='';$sdTo='';$vmText='';$configText=''
        if($Journal.DataUuid){$dataTo=Get-TemplateTargetUuid $Journal.DataUuid $from $to}
        if($Journal.SdUuid){$sdTo=Get-TemplateTargetUuid $Journal.SdUuid $from $to}
        $vmText=[string]$Journal.PreparedVmText;$configText=[string]$Journal.PreparedConfigText
        if(-not $vmText -and [IO.File]::Exists((Join-Path $fromRoot 'leidian.vbox'))){$vmText=[IO.File]::ReadAllText((Join-Path $fromRoot 'leidian.vbox'))}
        if(-not $vmText -and [IO.File]::Exists((Join-Path $fromStage 'payload\leidian.vbox'))){$vmText=[IO.File]::ReadAllText((Join-Path $fromStage 'payload\leidian.vbox'))}
        if(-not $configText -and [IO.File]::Exists((Join-Path $vms "config\leidian$from.config"))){$configText=[IO.File]::ReadAllText((Join-Path $vms "config\leidian$from.config"))}
        if(-not $configText -and [IO.File]::Exists((Join-Path $fromStage 'leidian.config'))){$configText=[IO.File]::ReadAllText((Join-Path $fromStage 'leidian.config'))}
        if($vmText){
            $xml=[xml]::new();$xml.XmlResolver=$null;$xml.PreserveWhitespace=$true;$xml.LoadXml($vmText)
            $machine=$xml.SelectSingleNode('//*[local-name()="Machine"]');$data=$xml.SelectSingleNode('//*[local-name()="HardDisk" and @location="data.vmdk"]')
            if(-not $machine -or $machine.name -cne "leidian$from" -or -not $data -or $data.uuid.Trim('{}') -ine $Journal.DataUuid){throw 'The conflicted VM does not belong to this replacement transaction. Existing files were preserved.'}
            $machine.SetAttribute('name',"leidian$to");$machine.SetAttribute('uuid',('{'+(Get-TemplateTargetUuid $machine.uuid.Trim('{}') $from $to)+'}'))
            $data.SetAttribute('uuid',"{$dataTo}")
            foreach($image in $xml.SelectNodes('//*[local-name()="Image"]')){if($image.uuid.Trim('{}') -ieq $Journal.DataUuid){$image.SetAttribute('uuid',"{$dataTo}")}}
            $vmText=$xml.OuterXml
        }
        if($configText){$configuration=ConvertFrom-Json $configText;$configuration|Add-Member NoteProperty 'statusSettings.playerName' "LDPlayer-$to" -Force;$configuration|Add-Member NoteProperty 'basicSettings.autoRun' $false -Force;$configText=$configuration|ConvertTo-Json -Depth 30}
        $rehome=[pscustomobject]@{FromId=$from;ToId=$to;Phase='Allocated';FromStage=$fromStage;ToStage=(Join-Path $vms ".joiner-replacement-$to-$($Journal.Token)");DataUuidFrom=$Journal.DataUuid;SdUuidFrom=$Journal.SdUuid;DataUuidTo=$dataTo;SdUuidTo=$sdTo;VmText=$vmText;ConfigText=$configText}
        $Journal|Add-Member NoteProperty IdReassignment $rehome -Force
        Write-TemplateStageManifest $JournalPath $Journal
    }
    $from=[int]$rehome.FromId;$to=[int]$rehome.ToId
    if($from -ne [int]$Journal.NewId -or $to -le $from -or $history.ContainsKey([string]$to) -or $Settings.LdPlayerIds -contains $to){throw 'The recorded fresh replacement ID is no longer available. No files were overwritten.'}
    if([IO.Path]::GetFullPath($rehome.FromStage) -ine [IO.Path]::GetFullPath((Join-Path $vms ".joiner-replacement-$from-$($Journal.Token)")) -or [IO.Path]::GetFullPath($rehome.ToStage) -ine [IO.Path]::GetFullPath((Join-Path $vms ".joiner-replacement-$to-$($Journal.Token)"))){throw 'The reassignment staging paths do not match this transaction.'}
    $fromRoot=Join-Path $vms "leidian$from";$toRoot=Join-Path $vms "leidian$to"
    $fromConfig=Join-Path $vms "config\leidian$from.config";$toConfig=Join-Path $vms "config\leidian$to.config"
    foreach($path in @($fromRoot,$toRoot,$fromConfig,$toConfig,$rehome.FromStage,$rehome.ToStage)){Assert-InstanceReplacementDirectory $path $vms}
    foreach($pair in @(@($rehome.FromStage,$rehome.ToStage),@($fromRoot,$toRoot),@($fromConfig,$toConfig))){
        if((Test-Path -LiteralPath $pair[0]) -and (Test-Path -LiteralPath $pair[1])){throw 'Both old and fresh replacement paths exist. Neither was overwritten.'}
    }
    $inventory=Get-BootInventory $Settings
    foreach($id in @([int]$Journal.OldId,$from,$to)){if($inventory.ContainsKey($id) -and ($inventory[$id].ProcessId -gt 0 -or $inventory[$id].AndroidStarted)){throw 'A conflicted replacement instance is running. Close it before its files can move to the fresh ID.'}}
    if([IO.Directory]::Exists($fromRoot)){
        if($Settings.LdPlayerIds -contains $from){throw 'Another active assignment owns the installed conflicting ID. Its files were left untouched.'}
        foreach($disk in @(@('data.vmdk',$rehome.DataUuidFrom,$rehome.DataUuidTo),@('sdcard.vmdk',$rehome.SdUuidFrom,$rehome.SdUuidTo))){
            $path=Join-Path $fromRoot $disk[0];Assert-InstanceReplacementDirectory $path $vms
            if(-not [IO.File]::Exists($path) -or (Get-TemplateDiskDescriptor $path).Uuid -ine $disk[1]){throw 'Installed files could not be proven to belong to the conflicted transaction. They were preserved.'}
        }
    }
    if([IO.Directory]::Exists($rehome.FromStage)){[IO.Directory]::Move($rehome.FromStage,$rehome.ToStage)}
    if([IO.Directory]::Exists($fromRoot)){[IO.Directory]::Move($fromRoot,$toRoot)}
    if([IO.File]::Exists($fromConfig)){[IO.File]::Move($fromConfig,$toConfig)}
    foreach($root in @((Join-Path $rehome.ToStage 'payload'),$toRoot)){
        if(-not [IO.Directory]::Exists($root)){continue}
        $ownerPath=Join-Path $root '.joiner-replacement-owner.json'
        if([IO.File]::Exists($ownerPath)){
            $owner=ConvertFrom-Json ([IO.File]::ReadAllText($ownerPath))
            if($owner.Token -cne $Journal.Token -or $owner.OldId -ne $Journal.OldId -or $owner.NewId -notin @($from,$to)){throw 'The moved replacement ownership record belongs to another transaction.'}
            $owner.NewId=$to;Write-TemplateStageManifest $ownerPath $owner
        }
        foreach($disk in @(@('data.vmdk',$rehome.DataUuidFrom,$rehome.DataUuidTo,$Journal.SourceDataUuid),@('sdcard.vmdk',$rehome.SdUuidFrom,$rehome.SdUuidTo,$Journal.SourceSdUuid))){
            $path=Join-Path $root $disk[0]
            if(-not [IO.File]::Exists($path)){continue}
            Assert-InstanceReplacementDirectory $path $vms;$uuid=(Get-TemplateDiskDescriptor $path).Uuid
            if($uuid -ine $disk[1] -and $uuid -ine $disk[2] -and $uuid -ine $disk[3]){throw 'A conflicted disk identity changed during reassignment. Its surviving file was kept.'}
            Set-TemplateDiskHostUuid $path $disk[2]
        }
        if($rehome.VmText -and [IO.File]::Exists((Join-Path $root 'leidian.vbox'))){[IO.File]::WriteAllText((Join-Path $root 'leidian.vbox'),$rehome.VmText,[Text.UTF8Encoding]::new($false))}
    }
    foreach($path in @((Join-Path $rehome.ToStage 'leidian.config'),$toConfig)){if($rehome.ConfigText -and [IO.File]::Exists($path)){[IO.File]::WriteAllText($path,$rehome.ConfigText,[Text.UTF8Encoding]::new($false))}}
    if($Settings.RestoreStateDirectory){
        $oldMarker=Join-Path $Settings.RestoreStateDirectory "template-accounts-$from.json"
        $newMarker=Join-Path $Settings.RestoreStateDirectory "template-accounts-$to.json"
        if([IO.File]::Exists($oldMarker)){
            $marker=ConvertFrom-Json ([IO.File]::ReadAllText($oldMarker))
            if($marker.Token -ceq $Journal.Token -and $marker.TargetIndex -eq $from){
                if([IO.File]::Exists($newMarker)){
                    $other=ConvertFrom-Json ([IO.File]::ReadAllText($newMarker))
                    if($other.Token -cne $Journal.Token -or $other.TargetIndex -ne $to){throw 'The fresh ID has a different pending account-cleanup record. Both records were preserved.'}
                }
                $marker.TargetIndex=$to;Write-TemplateStageManifest $newMarker $marker
                [IO.File]::Delete($oldMarker)
            }
        }
    }
    Restore-ReassignedAppDataMigration $Settings $Journal $from
    $Journal.NewId=$to;$Journal.Stage=$rehome.ToStage;$Journal.DataUuid=$rehome.DataUuidTo;$Journal.SdUuid=$rehome.SdUuidTo
    if($Journal.PreparedVmText){$Journal.PreparedVmText=$rehome.VmText};if($Journal.PreparedConfigText){$Journal.PreparedConfigText=$rehome.ConfigText}
    if($Journal.Phase -eq 'Ready'){$Journal.Phase='Installed'}
    $rehome.Phase='Completed';Write-TemplateStageManifest $JournalPath $Journal
    Write-FlowStatus "The previous replacement ID $from was already reserved. Reassigned this transaction to fresh ID $to without changing conflicting history or saved accounts."
}

function Get-ClosedInstanceVmSource {
    param($Settings,[int]$Id,[switch]$TemplateData)
    $vms=Join-Path $Settings.LdPlayerInstallPath 'vms';$old=Join-Path $vms "leidian$Id"
    foreach($name in @('leidian.vbox','leidian.vbox-prev','.joiner-recovered.vbox')){
        $path=Join-Path $old $name;Assert-InstanceReplacementDirectory $path $vms
        if([IO.File]::Exists($path)){return $path}
    }
    
    
    
    Assert-MovedInstanceSourceClosed $Settings $Id
    if($Id -eq 0){throw 'LDPlayer 0 has no VM registration file in its installation folder. Open LDPlayer 0 once to let LDPlayer generate it, then close it before using it as the template.'}
    $template=Get-LauncherTemplateFiles $Settings
    $xml=[xml]::new();$xml.XmlResolver=$null;$xml.PreserveWhitespace=$true;$xml.Load($template.VmFile)
    $machine=$xml.SelectSingleNode('//*[local-name()="Machine"]');$data=$xml.SelectSingleNode('//*[local-name()="HardDisk" and @location="data.vmdk"]')
    if(-not $machine -or $machine.name -cne 'leidian0' -or -not $data -or $data.type -cne 'Normal'){throw 'The fallback VM registration template is unsupported.'}
    $configPath=Join-Path $vms "config\leidian$Id.config";Assert-InstanceReplacementDirectory $configPath $vms
    $configuration=ConvertFrom-Json ([IO.File]::ReadAllText($configPath))
    $fromUuid=$data.uuid.Trim('{}')
    $dataUuid=if($TemplateData){Get-TemplateTargetUuid $fromUuid 0 $Id}else{(Get-TemplateDiskDescriptor (Join-Path $old 'data.vmdk')).Uuid}
    if($dataUuid -notmatch '^[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$'){throw 'The affected data disk has no valid host UUID; registration was not guessed.'}
    $machine.SetAttribute('name',"leidian$Id");$machine.SetAttribute('uuid',('{'+(Get-TemplateTargetUuid $machine.uuid.Trim('{}') 0 $Id)+'}'))
    $data.SetAttribute('uuid',"{$dataUuid}")
    foreach($image in $xml.SelectNodes('//*[local-name()="Image"]')){if($image.uuid.Trim('{}') -ieq $fromUuid){$image.SetAttribute('uuid',"{$dataUuid}")}}
    foreach($field in @(@('advancedSettings.cpuCount','CPU','count',1,128),@('advancedSettings.memorySize','Memory','RAMSize',64,131072))){
        $number=0;$node=$machine.SelectSingleNode('.//*[local-name()="'+$field[1]+'"]')
        if($node -and [int]::TryParse([string]$configuration.($field[0]),[ref]$number) -and $number -ge $field[3] -and $number -le $field[4]){$node.SetAttribute($field[2],[string]$number)}
    }
    $mac=([string]$configuration.'propertySettings.macAddress') -replace '[:-]',''
    $adapter=$machine.SelectSingleNode('.//*[local-name()="Adapter" and @slot="0"]')
    if($adapter -and $mac -match '^[a-fA-F0-9]{12}$'){$adapter.SetAttribute('MACAddress',$mac.ToUpperInvariant())}
    $path=Join-Path $old '.joiner-recovered.vbox';$temporary=$path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try{
        [IO.File]::WriteAllText($temporary,$xml.OuterXml,[Text.UTF8Encoding]::new($false))
        Assert-MovedInstanceSourceClosed $Settings $Id
        [IO.File]::Move($temporary,$path)
    }finally{if([IO.File]::Exists($temporary)){[IO.File]::Delete($temporary)}}
    Write-FlowStatus "Runtime VM registration was absent after shutdown. Rebuilt metadata for instance $Id; its app data and original configuration were kept."
    return $path
}

function New-InstanceReplacementPlan {
    param($Settings,[int]$OldId,[int]$NewId,[switch]$TemplateData)
    if($OldId -le 0 -or $NewId -le $OldId){throw 'The template cannot replace itself, and a replacement ID must be newer.'}
    $TemplateData=$false
    $backup=Get-DiskBackupEntry $Settings $OldId
    if(-not $backup){throw 'No verified emulator backup exists for this replacement.'}
    $backupId=[int]$backup.Manifest.SourceId
    $backupRoot=Get-DiskBackupRoot $Settings
    $install=[IO.Path]::GetFullPath($Settings.LdPlayerInstallPath);$vms=Join-Path $install 'vms'
    Assert-InstanceReplacementDirectory $vms $install
    $old=Join-Path $vms "leidian$OldId";$target=Join-Path $vms "leidian$NewId"
    foreach($path in @($old,$target,(Join-Path $vms 'config'))){Assert-InstanceReplacementDirectory $path $vms}
    $targetConfig=Join-Path $vms "config\leidian$NewId.config"
    if((Test-Path -LiteralPath $target) -or (Test-Path -LiteralPath $targetConfig)){throw 'The allocated replacement ID already has files; no existing instance will be overwritten.'}
    $sourceConfig=Join-Path $backup.Directory 'leidian.config'
    $sourceVm=Join-Path $backup.Directory 'leidian.vbox'
    $oldData=Join-Path $backup.Directory 'data.vmdk';$sd=Join-Path $backup.Directory 'sdcard.vmdk'
    $missing=New-Object 'System.Collections.Generic.List[string]'
    $copyData=if($TemplateData){(Get-LauncherTemplateFiles $Settings).DataFile}else{$oldData}
    if($TemplateData){$null=Resolve-LauncherRecoverySource -Settings $Settings -CheckClosed}
    foreach($file in @($sourceConfig,$sourceVm,$copyData,$sd)){
        if(-not ($TemplateData -and $file -ceq $copyData)){Assert-InstanceReplacementDirectory $file $backupRoot}
        if(-not [IO.File]::Exists($file)){$missing.Add($file)}
    }
    if($missing.Count){throw ('Replacement source file missing or inaccessible: '+($missing.ToArray() -join '; ')+'. No replacement files were copied; the original instance and saved app data were kept.')}
    $configuration=ConvertFrom-Json ([IO.File]::ReadAllText($sourceConfig))
    if($configuration.'basicSettings.standaloneSysVmdk'){throw 'This replacement supports the verified shared-system instance layout only.'}
    $xml=[xml]::new();$xml.XmlResolver=$null;$xml.PreserveWhitespace=$true;$xml.Load($sourceVm)
    $machine=$xml.SelectSingleNode('//*[local-name()="Machine"]')
    $data=$xml.SelectSingleNode('//*[local-name()="HardDisk" and @location="data.vmdk"]')
    if(-not $machine -or $machine.name -cne "leidian$backupId" -or -not $data -or $data.type -cne 'Normal'){throw 'The affected emulator VM registration is unsupported.'}
    $machineUuid=Get-TemplateTargetUuid $machine.uuid.Trim('{}') $backupId $NewId
    $sourceDataUuid=$data.uuid.Trim('{}');$dataUuid=Get-TemplateTargetUuid $sourceDataUuid $backupId $NewId
    $sdUuid=Get-TemplateTargetUuid (Get-TemplateDiskDescriptor $sd).Uuid $backupId $NewId
    if(-not $TemplateData -and (Get-TemplateDiskDescriptor $oldData).Uuid -ine $sourceDataUuid){throw 'The affected emulator data disk does not match its VM registration. Its files were preserved.'}
    foreach($disk in $xml.SelectNodes('//*[local-name()="HardDisk"]')){
        if($disk -eq $data){continue}
        if($disk.type -cne 'Readonly' -or [IO.Path]::GetFullPath($disk.location) -ine (Join-Path $install 'system.vmdk')){throw 'The affected emulator references an unsupported system disk.'}
    }
    $machine.SetAttribute('name',"leidian$NewId");$machine.SetAttribute('uuid',"{$machineUuid}")
    $data.SetAttribute('uuid',"{$dataUuid}")
    foreach($image in $xml.SelectNodes('//*[local-name()="Image"]')){if($image.uuid.Trim('{}') -ieq $sourceDataUuid){$image.SetAttribute('uuid',"{$dataUuid}")}}
    $configuration|Add-Member NoteProperty 'statusSettings.playerName' "LDPlayer-$NewId" -Force
    $configuration|Add-Member NoteProperty 'basicSettings.rootMode' $false -Force
    $configuration|Add-Member NoteProperty 'basicSettings.autoRun' $false -Force
    return @{OldId=$OldId;NewId=$NewId;OldDirectory=$old;TargetDirectory=$target;TargetConfig=$targetConfig;SourceConfig=$sourceConfig;SourceVm=$sourceVm;OldData=$oldData;CopyData=$copyData;SourceSd=$sd;DataUuid=$dataUuid;SdUuid=$sdUuid;VmText=$xml.OuterXml;ConfigText=(($configuration|ConvertTo-Json -Depth 30) -replace ('(?i)leidian'+[regex]::Escape([string]$backupId)+'(?=[\\/.""\s]|$)'),('leidian'+$NewId))}
}

function Prepare-InstanceReplacementFiles {
    param($Settings,$Journal,[string]$JournalPath)
    if($Journal.TransferMode -in @('Move','CopyDelete')){Prepare-MovedInstanceReplacementFiles $Settings $Journal $JournalPath;return}
    $plan=New-InstanceReplacementPlan $Settings $Journal.OldId $Journal.NewId
    $stage=$Journal.Stage;$vms=Join-Path $Settings.LdPlayerInstallPath 'vms'
    Assert-InstanceReplacementDirectory $stage $vms
    if([IO.Directory]::Exists($stage)){throw 'An unfinished staging directory needs verification before copying can continue.'}
    $locks=New-Object 'System.Collections.Generic.List[object]'
    try{
        
        
        foreach($file in @($plan.OldData,$plan.SourceSd,$plan.SourceVm,$plan.SourceConfig)){$locks.Add([IO.File]::Open($file,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read))}
        $null=[IO.Directory]::CreateDirectory((Join-Path $stage 'payload'))
        [IO.File]::Copy($plan.OldData,(Join-Path $stage 'payload\data.vmdk'),$false)
        [IO.File]::Copy($plan.SourceSd,(Join-Path $stage 'payload\sdcard.vmdk'),$false)
        if((Get-Item -LiteralPath $plan.OldData).Length -ne (Get-Item -LiteralPath (Join-Path $stage 'payload\data.vmdk')).Length){throw 'The copied data disk length could not be verified.'}
        if((Get-Item -LiteralPath $plan.SourceSd).Length -ne (Get-Item -LiteralPath (Join-Path $stage 'payload\sdcard.vmdk')).Length){throw 'The copied SD-card disk length could not be verified.'}
        Set-TemplateDiskHostUuid (Join-Path $stage 'payload\data.vmdk') $plan.DataUuid
        Set-TemplateDiskHostUuid (Join-Path $stage 'payload\sdcard.vmdk') $plan.SdUuid
        [IO.File]::WriteAllText((Join-Path $stage 'payload\leidian.vbox'),$plan.VmText,[Text.UTF8Encoding]::new($false))
        [IO.File]::WriteAllText((Join-Path $stage 'leidian.config'),$plan.ConfigText,[Text.UTF8Encoding]::new($false))
        $Journal|Add-Member NoteProperty SourceKind 'AffectedInstance' -Force
        $Journal.DataUuid=$plan.DataUuid;$Journal.SdUuid=$plan.SdUuid;$Journal.Phase='Prepared'
        Write-TemplateStageManifest $JournalPath $Journal
    }finally{foreach($lock in $locks){$lock.Dispose()}}
}

function Assert-MovedInstanceSourceClosed {
    param($Settings,[int]$OldId)
    
    
    $inventory=Get-BootInventory $Settings
    if($inventory.ContainsKey($OldId) -and ($inventory[$OldId].ProcessId -gt 0 -or $inventory[$OldId].AndroidStarted)){throw 'The source emulator is running. Moving and installation were postponed.'}
}

function Prepare-MovedInstanceReplacementFiles {
    param($Settings,$Journal,[string]$JournalPath)
    $vms=Join-Path $Settings.LdPlayerInstallPath 'vms';$stage=$Journal.Stage
    $expected=Join-Path $vms ".joiner-replacement-$($Journal.NewId)-$($Journal.Token)"
    if($Journal.OldId -le 0 -or $Journal.NewId -le $Journal.OldId -or $Journal.Token -notmatch '^[a-f0-9]{32}$' -or [IO.Path]::GetFullPath($stage) -ine [IO.Path]::GetFullPath($expected)){throw 'The replacement staging path does not match its journal.'}
    Assert-InstanceReplacementDirectory $stage $vms
    Assert-MovedInstanceSourceClosed $Settings $Journal.OldId
    if($Journal.Phase -eq 'Preparing'){
        $plan=New-InstanceReplacementPlan $Settings $Journal.OldId $Journal.NewId
        $backup=Get-DiskBackupEntry $Settings $Journal.OldId
        $sdItem=Get-Item -LiteralPath $plan.SourceSd
        Write-FlowStatus "Replacement $($Journal.OldId) -> $($Journal.NewId): using data.vmdk and sdcard.vmdk from the saved backup."
        $sdHash=$backup.Manifest.Files.'sdcard.vmdk'.Sha256
        foreach($entry in @{
            SourceKind='AffectedInstance';DataSource='DiskBackup';TransferMode='CopyDelete';BackupDirectory=$backup.Directory
            SdSource='DiskBackup';CurrentSdInstalledVerified=$false
            SourceDataUuid=(Get-TemplateDiskDescriptor $plan.CopyData).Uuid;SourceSdUuid=(Get-TemplateDiskDescriptor $plan.SourceSd).Uuid
            DataLength=$backup.Manifest.Files.'data.vmdk'.Length;SdLength=$sdItem.Length
            BackupDataHash=$backup.Manifest.Files.'data.vmdk'.Sha256;BackupSdHash=$sdHash
            PreparedVmText=$plan.VmText;PreparedConfigText=$plan.ConfigText;DataUuid=$plan.DataUuid;SdUuid=$plan.SdUuid
        }.GetEnumerator()){$Journal|Add-Member NoteProperty $entry.Key $entry.Value -Force}
        $Journal.Phase='Copying';Write-TemplateStageManifest $JournalPath $Journal
    }
    if($Journal.Phase -ne 'Copying' -or $Journal.DataSource -cne 'DiskBackup' -or -not $Journal.BackupDirectory){throw 'The replacement needs a verified disk-backup plan. Its existing files were kept.'}
    $backup=Get-DiskBackupEntry $Settings $Journal.OldId
    if(-not $backup -or [IO.Path]::GetFullPath($backup.Directory) -ine [IO.Path]::GetFullPath($Journal.BackupDirectory)){throw 'The reserved replacement backup is unavailable.'}
    $null=[IO.Directory]::CreateDirectory((Join-Path $stage 'payload'))
    foreach($disk in @(@('data.vmdk',$Journal.DataLength,$Journal.BackupDataHash,$Journal.SourceDataUuid,$Journal.DataUuid),@('sdcard.vmdk',$Journal.SdLength,$Journal.BackupSdHash,$Journal.SourceSdUuid,$Journal.SdUuid))){
        $target=Join-Path $stage ('payload\'+$disk[0])
        if($disk[0] -eq 'sdcard.vmdk' -and $Journal.SdSource -eq 'CurrentInstance'){
            Copy-CurrentInstanceReplacementSd $Settings $Journal $target
        }else{
            Copy-BackupReplacementDisk $Settings (Join-Path $backup.Directory $disk[0]) $target $disk[1] $disk[2] $disk[3] $disk[4]
        }
        Set-TemplateDiskHostUuid $target $disk[4]
        $verified=Join-Path ([IO.Path]::GetDirectoryName($target)) ([IO.Path]::GetFileName($target)+'.verified.json')
        $record=ConvertFrom-Json ([IO.File]::ReadAllText($verified));$item=Get-Item -LiteralPath $target
        if($record.TargetTicks -ne $item.LastWriteTimeUtc.Ticks){Write-TemplateStageManifest $verified @{SourceHash=$disk[2];TargetHash=(Get-FileHash -LiteralPath $target).Hash;TargetTicks=$item.LastWriteTimeUtc.Ticks}}
    }
    Write-ReplacementTextFile (Join-Path $stage 'payload\leidian.vbox') $Journal.PreparedVmText $vms
    Write-ReplacementTextFile (Join-Path $stage 'leidian.config') $Journal.PreparedConfigText $vms
    $Journal.Phase='Prepared';Write-TemplateStageManifest $JournalPath $Journal
}

function Copy-ReplacementTemplateData {
    param($Settings,$Journal)
    $vms=Join-Path $Settings.LdPlayerInstallPath 'vms'
    $source=if($Journal.TemplateDataPath){[string]$Journal.TemplateDataPath}else{Join-Path $vms 'leidian0\data.vmdk'};$target=Join-Path $Journal.Stage 'payload\data.vmdk'
    $temporary=Join-Path $Journal.Stage ('data-copy-'+$Journal.Token+'.tmp')
    foreach($path in @($target,$temporary)){Assert-InstanceReplacementDirectory $path $vms}
    if(Test-ReplacementDiskFile $target $Journal.DataLength @($Journal.SourceDataUuid,$Journal.DataUuid)){return}
    $template=Get-LauncherTemplateFiles $Settings
    if([IO.Path]::GetFullPath($source) -ine [IO.Path]::GetFullPath($template.DataFile)){throw 'The recorded template data path does not match installed LDPlayer 0. The recovery journal and emulator files were kept.'}
    $null=Resolve-LauncherRecoverySource -Settings $Settings -CheckClosed
    $sourceLock=[IO.File]::Open($source,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    try{
        $sourceFile=Get-Item -LiteralPath $source
        if($sourceFile.Length -ne $Journal.DataLength -or $sourceFile.LastWriteTimeUtc.Ticks -ne $Journal.TemplateDataWriteTicks -or (Get-TemplateDiskDescriptor $source).Uuid -ine $Journal.SourceDataUuid){throw 'Template 0 data changed during recovery. Its disk and the old emulator data were kept.'}
        
        
        if([IO.File]::Exists($temporary)){[IO.File]::Delete($temporary)}
        [IO.File]::Copy($source,$temporary,$false)
        if((Get-Item -LiteralPath $temporary).Length -ne $Journal.DataLength -or (Get-TemplateDiskDescriptor $temporary).Uuid -ine $Journal.SourceDataUuid){throw 'The copied template data disk could not be verified. The old data was kept.'}
        Flush-ReplacementFile $temporary
        $null=Resolve-LauncherRecoverySource -Settings $Settings -CheckClosed
        if([IO.File]::Exists($target)){[IO.File]::Replace($temporary,$target,[NullString]::Value)}else{[IO.File]::Move($temporary,$target)}
    }finally{$sourceLock.Dispose()}
}

function Complete-TemplateDataReplacementCleanup {
    param($Settings,$Journal,[string]$JournalPath)
    $vms=Join-Path $Settings.LdPlayerInstallPath 'vms'
    if($Journal.DataSource -cne 'Template0' -or $Journal.OldId -le 0 -or $Journal.NewId -le $Journal.OldId -or $Journal.Phase -ne 'Installed'){throw 'Fresh-data cleanup does not match an installed replacement.'}
    $oldData=Join-Path $vms "leidian$($Journal.OldId)\data.vmdk"
    $newData=Join-Path $vms "leidian$($Journal.NewId)\data.vmdk"
    foreach($path in @($oldData,$newData)){Assert-InstanceReplacementDirectory $path $vms}
    Assert-MovedInstanceSourceClosed $Settings $Journal.OldId
    $target=Get-RestoreTargetInfo -Id $Journal.NewId
    if($target.Name -cne "LDPlayer-$($Journal.NewId)" -or -not [IO.File]::Exists($newData) -or ($target.Running -and -not $Journal.TargetRunningVerified)){throw 'The new emulator data disk was not confirmed. The old data was not deleted.'}
    if(-not $target.Running -and ((Get-Item -LiteralPath $newData).Length -ne $Journal.DataLength -or (Get-TemplateDiskDescriptor $newData).Uuid -ine $Journal.DataUuid)){throw 'The new emulator data disk was not confirmed. The old data was not deleted.'}
    
    
    $marker=Join-Path $Settings.RestoreStateDirectory "template-accounts-$($Journal.NewId).json"
    if([IO.File]::Exists($marker)){
        $pending=ConvertFrom-Json ([IO.File]::ReadAllText($marker))
        if($pending.Token -cne $Journal.Token -or $pending.TargetIndex -ne $Journal.NewId){throw 'A different copied-account cleanup already owns the new ID.'}
    }elseif(-not $target.Running){Write-TemplateStageManifest $marker @{TargetIndex=$Journal.NewId;SourceIndex=0;Token=$Journal.Token;Packages=@($Settings.GamePackages);Cleared=@()}}
    
    
    $Journal|Add-Member NoteProperty OldDataDeleted (-not [IO.File]::Exists($oldData)) -Force
    Write-TemplateStageManifest $JournalPath $Journal
}

function Remove-ReplacedInstanceNative {
    param($Settings,$Journal,[string]$JournalPath)
    $Config=$Settings;$oldId=[int]$Journal.OldId
    if($oldId -le 0 -or [int]$Journal.NewId -le $oldId -or $Journal.Token -notmatch '^[a-f0-9]{32}$' -or $Journal.Phase -notin @('Installed','Ready','Completed')){throw 'Native deletion has no valid installed replacement identity. No emulator was deleted.'}
    $vms=Join-Path $Settings.LdPlayerInstallPath 'vms';$old=Join-Path $vms "leidian$oldId";$oldConfig=Join-Path $vms "config\leidian$oldId.config"
    foreach($path in @($old,$oldConfig)){Assert-InstanceReplacementDirectory $path $vms}
    Assert-ReplacementCleanupTarget $Settings $Journal
    Wait-InstanceReplacementSourcesClosed -OldId $oldId -Settings $Settings -Journal $Journal -JournalPath $JournalPath
    $inventory=Assert-ReplacementDeleteSourceStopped $Settings $Journal
    if([IO.Directory]::Exists($old)){foreach($item in @(Get-ChildItem -LiteralPath $old -Recurse -Force)){Assert-InstanceReplacementDirectory $item.FullName $vms}}
    if(-not $inventory.ContainsKey($oldId) -and ([IO.Directory]::Exists($old) -or [IO.File]::Exists($oldConfig))){Restore-ReplacementCleanupRegistration $Settings $Journal $JournalPath}
    $inventory=Assert-ReplacementDeleteSourceStopped $Settings $Journal
    if($inventory.ContainsKey($oldId)){
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before native instance deletion.')}
        $Journal|Add-Member NoteProperty SourceCleanupStarted $true -Force
        $Journal|Add-Member NoteProperty SourceDeleted $false -Force
        $Journal|Add-Member NoteProperty OldDataDeleted $false -Force
        Write-TemplateStageManifest $JournalPath $Journal
        $nativeFailure=''
        try{$null=Invoke-Ld -Arguments @('remove','--index',"$oldId") -TimeoutSeconds ([math]::Max(10,[int]$Settings.CommandTimeout))}
        catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch{$nativeFailure=$_.Exception.Message}
        $deadline=[datetime]::UtcNow.AddSeconds(10)
        do{
            $inventory=Get-BootInventory $Settings
            if(-not $inventory -or $inventory.Count -eq 0){throw 'Native deletion is waiting for a usable emulator list. Cleanup remains pending.'}
            $registered=$inventory.ContainsKey($oldId);$filesRemain=[IO.Directory]::Exists($old) -or [IO.File]::Exists($oldConfig)
            if(-not $registered -and -not $filesRemain){break}
            if($registered -and ($inventory[$oldId].ProcessId -gt 0 -or $inventory[$oldId].AndroidStarted)){throw "LDPlayer $oldId restarted during deletion. Cleanup remains pending."}
            if(-not $registered -or $nativeFailure -or [datetime]::UtcNow -ge $deadline){
                $detail=if(-not $registered){'Registration was removed but files remain. The next attempt will repair the old-ID config before native removal.'}elseif($nativeFailure){$nativeFailure}else{'LDPlayer has not finished removing the instance.'}
                throw "Native cleanup for LDPlayer $oldId is incomplete. $detail"
            }
            if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped while waiting for native deletion.')}
            Start-Sleep -Milliseconds 500
        }while($true)
        Write-FlowStatus "Old instance $oldId deleted by LDPlayer." -Key SourceDeleted -Emulator
    }
    $inventory=Assert-ReplacementDeleteSourceStopped $Settings $Journal
    if($inventory.ContainsKey($oldId) -or [IO.Directory]::Exists($old) -or [IO.File]::Exists($oldConfig)){throw 'Old instance cleanup is not complete. Its saved transaction remains pending.'}
    $Journal|Add-Member NoteProperty SourceDeleted $true -Force
    $Journal|Add-Member NoteProperty OldDataDeleted $true -Force
    $Journal|Add-Member NoteProperty SourceCleanupRegistrationPending $false -Force
    Write-TemplateStageManifest $JournalPath $Journal
}

function Complete-CopiedInstanceSourceCleanup {
    param($Settings,$Journal,[string]$JournalPath)
    $vms=Join-Path $Settings.LdPlayerInstallPath 'vms'
    $old=Join-Path $vms "leidian$($Journal.OldId)";$target=Join-Path $vms "leidian$($Journal.NewId)"
    $oldConfig=Join-Path $vms "config\leidian$($Journal.OldId).config"
    if($Journal.OldId -le 0 -or $Journal.NewId -le $Journal.OldId){throw 'Source cleanup has no verified replacement ownership record.'}
    foreach($path in @($old,$target,$oldConfig)){Assert-InstanceReplacementDirectory $path $vms}
    Assert-MovedInstanceSourceClosed $Settings $Journal.OldId
    $current=Get-RestoreTargetInfo -Id $Journal.NewId
    if($current.Name -cne "LDPlayer-$($Journal.NewId)" -or ($current.Running -and -not $Journal.TargetRunningVerified)){throw 'The replacement ownership must be verified before source cleanup.'}
    if(-not $current.Running){
    $vm=Join-Path $target 'leidian.vbox';$newConfig=Join-Path $vms "config\leidian$($Journal.NewId).config"
    foreach($path in @($vm,$newConfig)){Assert-InstanceReplacementDirectory $path $vms}
    if(-not [IO.File]::Exists($vm) -or -not [IO.File]::Exists($newConfig) -or [IO.File]::ReadAllText($vm) -cne $Journal.PreparedVmText -or [IO.File]::ReadAllText($newConfig) -cne $Journal.PreparedConfigText){throw 'The replacement VM/config could not be verified. The old emulator was kept.'}
    foreach($disk in @(@('data.vmdk',$Journal.DataLength,$Journal.DataUuid),@('sdcard.vmdk',$Journal.SdLength,$Journal.SdUuid))){
        $path=Join-Path $target $disk[0]
        if(-not [IO.File]::Exists($path) -or (Get-Item -LiteralPath $path).Length -ne $disk[1] -or (Get-TemplateDiskDescriptor $path).Uuid -ine $disk[2]){throw 'The replacement disk could not be verified. The old emulator was kept.'}
    }
    $xml=[xml]::new();$xml.XmlResolver=$null;$xml.Load((Join-Path $target 'leidian.vbox'))
    if($xml.SelectSingleNode('//*[local-name()="Machine"]').name -cne "leidian$($Journal.NewId)" -or -not [IO.File]::Exists((Join-Path $vms "config\leidian$($Journal.NewId).config"))){throw 'The replacement registration is incomplete. The old emulator was kept.'}
    }
    Remove-ReplacedInstanceNative $Settings $Journal $JournalPath
}

function Install-InstanceReplacementFiles {
    param($Settings,$Journal,[string]$JournalPath)
    $vms=Join-Path $Settings.LdPlayerInstallPath 'vms';$target=Join-Path $vms "leidian$($Journal.NewId)";$targetConfig=Join-Path $vms "config\leidian$($Journal.NewId).config"
    $stage=$Journal.Stage
    foreach($path in @($target,$targetConfig,$stage)){Assert-InstanceReplacementDirectory $path $vms}
    $inventory=Get-BootInventory $Settings
    if($inventory.ContainsKey([int]$Journal.NewId) -and ($inventory[[int]$Journal.NewId].ProcessId -gt 0 -or $inventory[[int]$Journal.NewId].AndroidStarted)){throw 'The replacement is running. File publication will retry after it is closed.'}
    $payload=Join-Path $stage 'payload'
    Assert-InstanceReplacementDirectory $payload $vms
    $ownerName='.joiner-replacement-owner.json'
    $ownership=@{OldId=$Journal.OldId;NewId=$Journal.NewId;Token=$Journal.Token}
    if([IO.Directory]::Exists($payload)){
        if([IO.Directory]::Exists($target)){throw 'Replacement files already exist at the selected ID. Nothing was overwritten.'}
        if((Get-TemplateDiskDescriptor (Join-Path $payload 'data.vmdk')).Uuid -ine $Journal.DataUuid -or (Get-TemplateDiskDescriptor (Join-Path $payload 'sdcard.vmdk')).Uuid -ine $Journal.SdUuid){throw 'Prepared disk identities do not match the replacement journal.'}
        Write-TemplateStageManifest (Join-Path $payload $ownerName) $ownership
        $Journal.Phase='Installing';Write-TemplateStageManifest $JournalPath $Journal
        [IO.Directory]::Move($payload,$target)
    }
    if(-not [IO.Directory]::Exists($target)){throw 'Replacement publication is unfinished. Its recorded files and ID were kept for retry.'}
    $ownerPath=Join-Path $target $ownerName;Assert-InstanceReplacementDirectory $ownerPath $vms
    if([IO.File]::Exists($ownerPath)){
        $owner=ConvertFrom-Json ([IO.File]::ReadAllText($ownerPath))
        if($owner.Token -cne $Journal.Token -or $owner.OldId -ne $Journal.OldId -or $owner.NewId -ne $Journal.NewId){throw 'Another transaction owns the installed replacement. Its files were kept.'}
    }else{
        
        
        if(-not (Test-ReplacementDiskFile (Join-Path $target 'data.vmdk') $Journal.DataLength @($Journal.DataUuid)) -or -not (Test-ReplacementDiskFile (Join-Path $target 'sdcard.vmdk') $Journal.SdLength @($Journal.SdUuid)) -or [IO.File]::ReadAllText((Join-Path $target 'leidian.vbox')) -cne $Journal.PreparedVmText){throw 'The partial installation does not match its recorded owner. Existing files were kept.'}
        Write-TemplateStageManifest $ownerPath $ownership
    }
    foreach($disk in @(@('data.vmdk',$Journal.DataLength,$Journal.SourceDataUuid,$Journal.DataUuid),@('sdcard.vmdk',$Journal.SdLength,$Journal.SourceSdUuid,$Journal.SdUuid))){
        $installed=Join-Path $target $disk[0]
        if(-not (Test-ReplacementDiskFile $installed $disk[1] @($disk[3]))){
            $source=Join-Path $vms "leidian$($Journal.OldId)\$($disk[0])"
            if($disk[0] -eq 'data.vmdk' -and $Journal.DataSource -eq 'Template0'){$source=(Get-LauncherTemplateFiles $Settings).DataFile;$null=Resolve-LauncherRecoverySource $Settings -CheckClosed}
                        if($Journal.DataSource -eq 'DiskBackup'){
                if($disk[0] -eq 'sdcard.vmdk' -and $Journal.SdSource -eq 'CurrentInstance'){
                    Copy-CurrentInstanceReplacementSd $Settings $Journal $installed
                }else{
                    $source=Join-Path $Journal.BackupDirectory $disk[0]
                    $hash=if($disk[0] -eq 'data.vmdk'){$Journal.BackupDataHash}else{$Journal.BackupSdHash}
                    Copy-BackupReplacementDisk $Settings $source $installed $disk[1] $hash $disk[2] $disk[3]
                }
            }else{Copy-ReplacementDiskFile $source $installed $disk[1] $disk[2] $disk[3] $vms}
            Set-TemplateDiskHostUuid $installed $disk[3]
        }
    }
    Write-ReplacementTextFile (Join-Path $target 'leidian.vbox') $Journal.PreparedVmText $vms
    $stagedConfig=Join-Path $stage 'leidian.config'
    if([IO.File]::Exists($stagedConfig)){
        if([IO.File]::ReadAllText($stagedConfig) -cne $Journal.PreparedConfigText){Write-ReplacementTextFile $stagedConfig $Journal.PreparedConfigText $vms}
        if(-not [IO.File]::Exists($targetConfig)){[IO.File]::Move($stagedConfig,$targetConfig)}
    }
    Write-ReplacementTextFile $targetConfig $Journal.PreparedConfigText $vms
    Assert-InstalledInstanceReplacement $Settings $Journal
    $Journal.Phase='Installed';Write-TemplateStageManifest $JournalPath $Journal
}

function Assert-InstalledInstanceReplacement {
    param($Settings,$Journal,[switch]$AllowRunning)
    $vms=Join-Path $Settings.LdPlayerInstallPath 'vms';$target=Join-Path $vms "leidian$($Journal.NewId)"
    if($Journal.OldId -le 0 -or $Journal.NewId -le $Journal.OldId){throw 'Replacement identity is invalid.'}
    $current=Get-RestoreTargetInfo -Id $Journal.NewId
    if(($current.Running -and -not $AllowRunning) -or $current.Name -cne "LDPlayer-$($Journal.NewId)"){throw 'The installed replacement does not match the expected closed instance.'}
    if($current.Running){
        $ownerPath=Join-Path $target '.joiner-replacement-owner.json';Assert-InstanceReplacementDirectory $ownerPath $vms
        $owned=$false
        if([IO.File]::Exists($ownerPath)){
            $owner=ConvertFrom-Json ([IO.File]::ReadAllText($ownerPath))
            if($owner.Token -cne $Journal.Token -or $owner.OldId -ne $Journal.OldId -or $owner.NewId -ne $Journal.NewId){throw 'The running replacement belongs to another transaction. It was left untouched.'}
            $owned=$true
        }else{
            $history=Read-InstanceReplacementHistory $Settings
            $owned=$history.ContainsKey([string]$Journal.NewId) -and $history[[string]$Journal.NewId] -eq $Journal.OldId
        }
        if(-not $owned -or $Journal.Phase -notin @('Installed','Ready','Completed')){throw 'The running instance cannot be proven to be this completed file replacement. It was left untouched.'}
    }
    foreach($disk in @(@('data.vmdk',$Journal.DataUuid,$Journal.DataLength),@('sdcard.vmdk',$Journal.SdUuid,$Journal.SdLength))){
        $path=Join-Path $target $disk[0];Assert-InstanceReplacementDirectory $path $vms
        if($current.Running){
            if(-not [IO.File]::Exists($path) -or (Get-Item -LiteralPath $path).Length -le 0){throw 'A running replacement disk is missing. The emulator was left untouched.'}
        }elseif(-not (Test-ReplacementDiskFile $path $disk[2] @($disk[1]))){throw 'Installed replacement disk verification failed. Handoff was postponed.'}
    }
    $vm=Join-Path $target 'leidian.vbox';$registration=Join-Path $vms "config\leidian$($Journal.NewId).config"
    if(-not [IO.File]::Exists($vm) -and [IO.File]::Exists($vm+'-prev')){$vm+='-prev'}
    foreach($path in @($vm,$registration)){Assert-InstanceReplacementDirectory $path $vms;if(-not [IO.File]::Exists($path)){throw 'Installed replacement registration is missing. Handoff was postponed.'}}
    $xml=[xml]::new();$xml.XmlResolver=$null;$xml.Load($vm)
    $machine=$xml.SelectSingleNode('//*[local-name()="Machine"]');$data=$xml.SelectSingleNode('//*[local-name()="HardDisk" and @location="data.vmdk"]')
    if(-not $machine -or $machine.name -cne "leidian$($Journal.NewId)" -or -not $data -or $data.uuid.Trim('{}') -ine $Journal.DataUuid){throw 'Installed replacement VM identity does not match its disks.'}
    if($Journal.SdSource -in @('CurrentInstance','DiskBackup')){
        if($current.Running){
            if(-not $Journal.CurrentSdInstalledVerified){throw 'The replacement SD disk has not completed verification. Old emulator cleanup was postponed.'}
        }else{
            if($Journal.SdSource -eq 'DiskBackup'){Copy-SavedInstanceReplacementSd $Settings $Journal (Join-Path $target 'sdcard.vmdk')}
            else{Copy-CurrentInstanceReplacementSd $Settings $Journal (Join-Path $target 'sdcard.vmdk')}
            $Journal|Add-Member NoteProperty CurrentSdInstalledVerified $true -Force
        }
    }
    $Journal|Add-Member NoteProperty TargetRunningVerified ([bool]$current.Running) -Force
}

function Complete-InstanceReplacementMetadata {
    param($Settings,$Journal,[string]$JournalPath)
    $Config=$Settings
    if($Journal.Phase -eq 'Completed'){return}
    if($Journal.Phase -eq 'Ready' -and [int]$Journal.Version -ge 2 -and -not $Journal.DeferredSourceCleanup){
        Assert-InstalledInstanceReplacement $Settings $Journal -AllowRunning
        $old=Join-Path $Settings.LdPlayerInstallPath "vms\leidian$($Journal.OldId)";$oldConfig=Join-Path $Settings.LdPlayerInstallPath "vms\config\leidian$($Journal.OldId).config"
        if(-not [IO.Directory]::Exists($old) -and -not [IO.File]::Exists($oldConfig)){Remove-ReplacedInstanceNative $Settings $Journal $JournalPath;return}
        $Journal.Phase='Installed';Write-TemplateStageManifest $JournalPath $Journal
    }
    $paths=Get-InstanceReplacementPaths $Settings;$history=Read-InstanceReplacementHistory $Settings
    $newKey=[string]$Journal.NewId
    if($history.ContainsKey($newKey) -and $history[$newKey] -ne $Journal.OldId){throw 'Replacement ID history conflicts with a different old instance.'}
    $Journal|Add-Member NoteProperty Version 2 -Force
    Set-InstanceReplacementStep $Journal $JournalPath 'Verifying replacement'
    Assert-InstalledInstanceReplacement $Settings $Journal -AllowRunning
    Set-InstanceReplacementStep $Journal $JournalPath 'Moving backup to the new ID'
    Move-GameAppDataIdentity $Settings $Journal
    $history[$newKey]=[int]$Journal.OldId
    Write-TemplateStageManifest $paths.History @{Version=1;Origins=$history}
    $values=Read-LauncherUiConfig $Settings.ConfigFilePath
    $excluded=@($values.ExcludedLdPlayerIds -split ','|Where-Object{$_ -match '^\d+$'}|ForEach-Object{[int]$_})
    $excluded=@(@($excluded)+@([int]$Journal.OldId)|Where-Object{$_ -ne $Journal.NewId}|Sort-Object -Unique)
    Set-InstanceReplacementStep $Journal $JournalPath 'Removing old emulator'
    
    if($Journal.DataSource -eq 'Template0'){Complete-TemplateDataReplacementCleanup $Settings $Journal $JournalPath}
    if($Journal.TransferMode -eq 'CopyDelete'){Complete-CopiedInstanceSourceCleanup $Settings $Journal $JournalPath}
    if($Journal.TransferMode -ne 'CopyDelete'){
        Remove-ReplacedInstanceNative $Settings $Journal $JournalPath
    }
    $Journal|Add-Member NoteProperty DeferredSourceCleanup $null -Force
    Set-InstanceReplacementStep $Journal $JournalPath 'Updating excluded IDs'
    Set-LauncherConfigValues -Path $Settings.ConfigFilePath -Values @{ExcludedLdPlayerIds=($excluded -join ',')} -Automatic
    $saved=Read-LauncherUiConfig $Settings.ConfigFilePath
    $savedExcluded=@($saved.ExcludedLdPlayerIds -split ','|Where-Object{$_ -match '^\d+$'}|ForEach-Object{[int]$_})
    if($savedExcluded -notcontains [int]$Journal.OldId -or $savedExcluded -contains [int]$Journal.NewId){throw 'Replacement exclusions are not saved yet. Metadata will retry.'}
    $Journal.Phase='Ready';$Journal|Add-Member NoteProperty Step 'Transferring worker to the new ID' -Force
    Write-TemplateStageManifest $JournalPath $Journal
}



function Get-ReplacementSourceHostProcesses {
    param($Settings,[int]$OldId,$Previous=@(),$Inventory=$null)
    if($OldId -le 0){throw 'Template 0 cannot be closed by instance replacement.'}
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

function Stop-ReplacementSourceHostProcess {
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

function Wait-InstanceReplacementSourcesClosed {
    param([int]$OldId,$Settings=$Config,$Journal=$null,[string]$JournalPath='')
    if($OldId -le 0){throw 'Template 0 cannot be closed by instance replacement.'}
    $Config=$Settings;$InstanceIndex=$OldId
    $inventory=Get-BootInventory $Settings
    if($null -eq $inventory -or $inventory.Count -eq 0){throw 'Source shutdown is waiting for a usable LDPlayer inventory.'}
    $previous=if($Journal){@($Journal.SourceHostProcesses)}else{@()}
    $owned=@(Get-ReplacementSourceHostProcesses $Settings $OldId $previous $inventory)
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
        $owned=@(Get-ReplacementSourceHostProcesses $Settings $OldId $owned $inventory)
        $running=$inventory.ContainsKey($OldId) -and ($inventory[$OldId].ProcessId -gt 0 -or $inventory[$OldId].AndroidStarted)
        if(-not $running -and $owned.Count -eq 0){$stopped++}else{$stopped=0}
        if($stopped -ge 2){break}
        if(-not $forced -and [datetime]::UtcNow -ge $grace){
            foreach($record in $owned){Stop-ReplacementSourceHostProcess $Settings $OldId $record}
            $forced=$true
        }
        if([datetime]::UtcNow -ge $deadline){throw "Old LDPlayer $OldId processes have not fully exited. No files were copied or deleted; this replacement will retry. $quitError"}
        Start-Sleep -Milliseconds 1000
    }
    Write-FlowStatus "Old emulator closed; its processes have exited."
}

function Invoke-InstanceReplacement {
    param([switch]$FreshData)
    if(-not (Test-LauncherServerGroupId $Config $InstanceIndex)){throw 'This emulator is outside the selected server-link group.'}
    $paths=Get-InstanceReplacementPaths $Config;$legacy=$null
    $path=Join-Path $paths.State "replacement-$InstanceIndex.json"
    if([IO.File]::Exists($path)){$legacy=ConvertFrom-Json ([IO.File]::ReadAllText($path))}
    if($legacy -and (Test-InstanceReplacementPending $legacy)){
        $script:PendingRecoveryKind='AdbConnection'
        Invoke-AdbInstanceReplacement -FreshData:$FreshData
    }elseif($script:PendingRecoveryKind -ceq 'AdbConnection'){
        Invoke-AdbInstanceReplacement -FreshData:$FreshData
    }else{Invoke-DataReplacement}
}

function Invoke-WorkerWithInstanceReplacement {
    $Config=$Config.Clone();$InstanceIndex=[int]$InstanceIndex
    while($true){
        $paths=Get-InstanceReplacementPaths $Config
        if($paths -and [IO.File]::Exists((Join-Path $paths.State "replacement-$InstanceIndex.json"))){
            $savedReplacement=ConvertFrom-Json ([IO.File]::ReadAllText((Join-Path $paths.State "replacement-$InstanceIndex.json")))
            if((Test-InstanceReplacementPending $savedReplacement) -or ($script:ActiveInstanceReplacementToken -and $script:ActiveInstanceReplacementToken -ceq $savedReplacement.Token)){$script:PendingInstanceReplacement=$true}
        }
        try{
            if($Config.LauncherVpnOnly){
                Assert-LauncherVpnOnlyDataRecoverySafe
                $instanceRecovery=$savedReplacement -and (Test-InstanceReplacementPending $savedReplacement)
                if(-not $instanceRecovery -and $script:PendingRecoveryKind -cne 'AdbConnection'){
                    $script:PendingInstanceReplacement=$false;$script:PendingEmulatorRestore=$null
                    $script:PendingRecoveryKind=$null;$script:PendingRecoveryReason=$null;$script:ActiveDataReplacementToken=$null
                }
            }elseif(Read-PendingDataReplacement){Invoke-DataReplacement}
            if($script:PendingInstanceReplacement){Invoke-InstanceReplacement}
            $action=Invoke-ResilientEmulatorFlow
            if($script:PoolRole){return $action}
            return
        }catch [OperationCanceledException]{
            if($_.Exception.Data['InstanceReplacementRetired']){
                if($script:BootRequestRecord.Phase -in @('SettingUp','Waiting')){Set-BootRequestPhase Finished}
                return 'Retired'
            }
            if(-not $_.Exception.Data['InstanceReplacementId']){throw}
            $oldId=$InstanceIndex;$InstanceIndex=[int]$_.Exception.Data['InstanceReplacementId']
            if($script:PoolRole){$script:PoolAppState=$null;$script:PoolReplacementConfig=$Config}
            $boot=$_.Exception.Data['ReplacementBoot'];$script:BootRequestRecord=$null
            if($boot){$script:BootRequestRecord=@{Id=$InstanceIndex;Token=[string]$boot.Token;Phase=[string]$boot.Phase;RestartRunning=$false}}
            $script:BootRequestPath=Join-Path ([IO.Path]::GetDirectoryName($LaunchStateFile)) "boot-request-$InstanceIndex.json"
            $Config.LdPlayerIds=@($Config.LdPlayerIds|ForEach-Object{if($_ -eq $oldId){$InstanceIndex}else{$_}}|Sort-Object -Unique)
            $script:PendingInstanceReplacement=$false;$script:ActiveInstanceReplacementToken=$null;$script:PendingEmulatorRestore=$null;$script:PendingRecoveryKind=$null;$script:PendingRecoveryReason=$null
            Reset-AppCrashTracking
            $script:HybridForceJoinAfterRecovery=$true
            $script:PackageCheckRestartPending=$false;Reset-PackageCheckRecovery
            $script:CurrentEmulatorInstance=$null;$script:RequiredAppsCheckedKey=$null;;$script:AppDataBootIdentity=0;$script:AppDataAdbSerial=$null
            ;;$script:LoadedAppDataCaptures=@{};;;;
            $script:VpnVerifiedBoot=0;$script:EmulatorUptimeProcessId=0;$script:StartupFailureCount=0;$script:GameLinkSentAt=@{}
            Clear-ProcessCheckCache
            Write-FlowStatus "Worker assigned to instance $InstanceIndex. Starting normal setup." -Emulator
        }catch{
            if(Resolve-HybridGameStatusReadFailure $_.Exception){continue}
            if($script:PoolRole){
                $package=[string]$_.Exception.Data['GamePackage'];if(-not $package){$package=$script:PoolActivePackage}
                if(-not $package){$package=$Config.GamePackage}
                $healthOnly=[bool]$_.Exception.Data['GameStatusReadFailed']
                if($script:PoolRole -eq 'Monitor'){
                    if(Request-MonitorQuickRecovery -Package $package -Failure $_.Exception -HealthOnly:$healthOnly -EmulatorOnly:($script:RecoveryScope -in @('Startup','Packages','VPN'))){Assert-PoolSetupTurn}
                    return 'Monitoring'
                }
                $script:PoolPendingRecovery=@{Package=$package;HealthOnly=$healthOnly;EmulatorOnly=($script:RecoveryScope -in @('Startup','Packages','VPN'))}
                if($script:PoolAppState -and -not $healthOnly){foreach($app in $script:PoolAppState.Apps){if($app.Config.GamePackage -ceq $package){$app.Ready=$false}}}
                if($script:PoolRole -eq 'Monitor'){Assert-PoolSetupTurn}
            }
            Write-WorkerRetryStatus -Failure $_.Exception -RetrySeconds $Config.RetryDelay -ReplacementActive:([bool]$script:PendingInstanceReplacement)
            Wait-FlowPause ([math]::Max(1,$Config.RetryDelay))
        }
    }
}

function Update-InstanceReplacementHandoffs {
    param($Settings,$Jobs,$Scheduler)
    foreach($file in @(Get-ChildItem -LiteralPath $Settings.ReplacementHandoffDirectory -Filter 'handoff-*.json' -File)){
        $event=ConvertFrom-Json ([IO.File]::ReadAllText($file.FullName))
        $oldId=[int]$event.OldId;$newId=[int]$event.NewId
        if(-not (Test-LauncherServerGroupId $Settings $oldId)){continue}
        if($oldId -le 0 -or $newId -le $oldId -or $event.Token -notmatch '^[a-f0-9]{32}$'){throw 'A replacement worker handoff is invalid.'}
        $commitMutex=New-Object Threading.Mutex $false,($Settings.RestoreMutexName+'-NewInstance');$commitHeld=$false
        try{
        try{$commitHeld=$commitMutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$commitHeld=$true}
        if(-not $commitHeld){continue}
        $replacementPaths=Get-InstanceReplacementPaths $Settings;$journalPath=Join-Path $replacementPaths.State "replacement-$oldId.json"
        if([IO.File]::Exists($journalPath)){
            $preflight=ConvertFrom-Json ([IO.File]::ReadAllText($journalPath))
            if([int]$preflight.Version -ge 2 -and ($preflight.Token -cne $event.Token -or $preflight.NewId -ne $newId -or $preflight.Phase -notin @('Ready','Completed'))){throw 'Replacement file work is unfinished. Its handoff will wait without changing workers or slots.'}
        }
        $job=@($Jobs|Where-Object{$_.Name -ceq "LDPlayer-$oldId"})|Select-Object -First 1
        $newJob=@($Jobs|Where-Object{$_.Name -ceq "LDPlayer-$newId"})|Select-Object -First 1
        if($job -and $newJob){
            
            
            if(-not $event.ConflictReported){
                $event|Add-Member NoteProperty ConflictReported $true -Force
                Write-TemplateStageManifest $file.FullName $event
                Write-Host "Replacement handoff $oldId -> $newId is paused: ID $newId already has a worker. Existing assignments and loading slots were kept; other emulators can continue."
            }
            continue
        }
        
        
        if(-not $job){$job=$newJob}
        if(-not $job){continue}
        $boot=$null;$oldRequest=Join-Path $Scheduler.Directory "boot-request-$oldId.json"
        if([IO.File]::Exists($oldRequest)){
            $request=ConvertFrom-Json ([IO.File]::ReadAllText($oldRequest))
            if($Scheduler.Active.ContainsKey($oldId)){
                $active=$Scheduler.Active[$oldId]
                if($active.Token -cne $request.Token){throw 'The old loading reservation changed before handoff.'}
                $boot=@{Id=$newId;Token=$active.Token;Phase='SettingUp';RestartRunning=$false}
                $Scheduler.Active[$newId]=$active;$Scheduler.Active.Remove($oldId)
                Write-RestoreQueueRecord (Join-Path $Scheduler.Directory "boot-request-$newId.json") $boot
                Write-RestoreQueueRecord (Join-Path $Scheduler.Directory "boot-grant-$newId.json") $active
            }
        }
        if(-not $boot -and $Scheduler.Active.ContainsKey($newId)){
            $active=$Scheduler.Active[$newId]
            $boot=@{Id=$newId;Token=$active.Token;Phase='SettingUp';RestartRunning=$false}
            Write-RestoreQueueRecord (Join-Path $Scheduler.Directory "boot-request-$newId.json") $boot
            Write-RestoreQueueRecord (Join-Path $Scheduler.Directory "boot-grant-$newId.json") $active
        }
        $Settings.LdPlayerIds=@($Settings.LdPlayerIds|ForEach-Object{if($_ -eq $oldId){$newId}else{$_}}|Sort-Object -Unique)
        $Settings.ExcludedLdPlayerIds=@(@($Settings.ExcludedLdPlayerIds)+@($oldId)|Where-Object{$_ -ne $newId}|Sort-Object -Unique)
        $Scheduler.InitialPending=@($Scheduler.InitialPending|ForEach-Object{if($_ -eq $oldId){$newId}else{$_}}|Sort-Object -Unique)
        $job.Name="LDPlayer-$newId"
        
        $values=Read-LauncherUiConfig $Settings.ConfigFilePath
        $excluded=@($values.ExcludedLdPlayerIds -split ','|Where-Object{$_ -match '^\d+$'}|ForEach-Object{[int]$_})
        $excluded=@(@($excluded)+@($oldId)|Where-Object{$_ -ne $newId}|Sort-Object -Unique)
        if(($excluded -join ',') -cne [string]$values.ExcludedLdPlayerIds){Set-LauncherConfigValues -Path $Settings.ConfigFilePath -Values @{ExcludedLdPlayerIds=($excluded -join ',')} -Automatic}
        foreach($path in @($oldRequest,(Join-Path $Scheduler.Directory "boot-grant-$oldId.json"))){if([IO.File]::Exists($path)){[IO.File]::Delete($path)}}
        $replacementPaths=Get-InstanceReplacementPaths $Settings;$journalPath=Join-Path $replacementPaths.State "replacement-$oldId.json"
        if([IO.File]::Exists($journalPath)){
            $journal=ConvertFrom-Json ([IO.File]::ReadAllText($journalPath))
            if([int]$journal.Version -ge 2){
                if($journal.Token -cne $event.Token -or $journal.NewId -ne $newId -or $journal.Phase -notin @('Ready','Completed')){throw 'The replacement handoff does not match a finished file transaction.'}
                $journal.Phase='Completed';$journal|Add-Member NoteProperty Step 'Completed' -Force
                $journal|Add-Member NoteProperty HandoffSession $Settings.ReplacementHandoffDirectory -Force
                $journal|Add-Member NoteProperty HandoffBoot $boot -Force
                Write-TemplateStageManifest $journalPath $journal
            }
        }
        Write-TemplateStageManifest (Join-Path $Settings.ReplacementHandoffDirectory "ack-$oldId.json") @{Token=$event.Token;NewId=$newId;Boot=$boot}
        [IO.File]::Delete($file.FullName)
        Write-Host "LDPlayer $oldId was excluded and replaced by $newId. Its worker, server assignment and loading reservation now use the new ID."
        }finally{if($commitHeld){$commitMutex.ReleaseMutex()};$commitMutex.Dispose()}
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





function Remove-TemplateStageDirectory {
    param([string]$Path,[string]$TargetDirectory)
    $full=[IO.Path]::GetFullPath($Path);$parent=[IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($TargetDirectory)).TrimEnd('\')+'\'
    $index=[IO.Path]::GetFileName($TargetDirectory) -replace '^leidian',''
    if(-not $full.StartsWith($parent,[StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetDirectoryName($full).TrimEnd('\') -ine $parent.TrimEnd('\') -or [IO.Path]::GetFileName($full) -notmatch ('^\.codex-template-'+[regex]::Escape($index)+'-[0-9a-f]{32}$')){throw 'Refusing cleanup outside the exact template staging directory.'}
    if(Test-Path -LiteralPath $full){if((Get-Item -LiteralPath $full).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Refusing redirected staging-directory cleanup.'};[IO.Directory]::Delete($full,$true)}
}


function Get-TemplateDiskPlan {
    param([string]$InstallPath,[int]$SourceIndex,[int]$TargetIndex,[string]$TargetName)
    if($SourceIndex -lt 0 -or $TargetIndex -lt 0 -or $SourceIndex -eq $TargetIndex){throw 'The template cannot replace its own data disk.'}
    $vms=Join-Path ([IO.Path]::GetFullPath($InstallPath)) 'vms'
    $source=Join-Path $vms ('leidian'+$SourceIndex);$target=Join-Path $vms ('leidian'+$TargetIndex)
    foreach($path in @($vms,$source,$target)){
        if(-not (Test-Path -LiteralPath $path -PathType Container) -or ((Get-Item -LiteralPath $path).Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'An expected instance directory is missing or redirected. No disk was replaced.'}
    }
    $sourceDisk=Join-Path $source 'data.vmdk';$targetDisk=Join-Path $target 'data.vmdk'
    $descriptor=Get-TemplateDiskDescriptor $sourceDisk
    $targetUuid='';$vmPath=Join-Path $target 'leidian.vbox'
    if(Test-Path -LiteralPath $vmPath){
        $vm=[xml]::new();$vm.Load($vmPath)
        $disk=$vm.SelectSingleNode('//*[local-name()="HardDisk" and @location="data.vmdk"]')
        if(-not $disk -or $disk.type -cne 'Normal'){throw 'Target data-disk registration is unsupported; its settings were kept unchanged.'}
        $targetUuid=$disk.uuid.Trim('{}')
    }elseif(Test-Path -LiteralPath $targetDisk){
        try{$targetUuid=(Get-TemplateDiskDescriptor $targetDisk).Uuid}catch{}
    }
    if(-not $targetUuid){$targetUuid=Get-TemplateTargetUuid $descriptor.Uuid $SourceIndex $TargetIndex}
    if($targetUuid -notmatch '^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$'){throw 'Target disk identity could not be verified.'}
    foreach($path in @($sourceDisk,$targetDisk)){
        if((Test-Path -LiteralPath $path) -and ((Get-Item -LiteralPath $path).Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Data-disk replacement does not follow redirected files.'}
    }
    return [pscustomobject]@{SourceIndex=$SourceIndex;TargetIndex=$TargetIndex;SourceDirectory=$source;TargetDirectory=$target;SourceDisk=$sourceDisk;TargetDisk=$targetDisk;TargetConfig=(Join-Path $vms ('config\leidian'+$TargetIndex+'.config'));TargetName=$TargetName;DataUuid=$targetUuid}
}

function New-TemplateDiskStage {
    param($Plan)
    $token=[guid]::NewGuid().ToString('N')
    $stage=Join-Path ([IO.Path]::GetDirectoryName($Plan.TargetDirectory)) ('.codex-template-'+$Plan.TargetIndex+'-'+$token)
    $ready=$false;$sourceLock=$null
    try{
        $sourceLock=[IO.File]::Open($Plan.SourceDisk,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
        $null=New-Item -ItemType Directory -Path $stage
        $stagedDisk=Join-Path $stage 'data.vmdk'
        [IO.File]::Copy($Plan.SourceDisk,$stagedDisk,$false)
        if((Get-Item -LiteralPath $stagedDisk).Length -ne $sourceLock.Length){throw 'Prepared data-disk length differs from the template.'}
        
        Set-TemplateDiskHostUuid $stagedDisk $Plan.DataUuid
        $manifest=[ordered]@{Kind='DataDisk';SourceIndex=$Plan.SourceIndex;TargetIndex=$Plan.TargetIndex;TargetName=$Plan.TargetName;Token=$token;Phase='Prepared';SourceDirectory=$Plan.SourceDirectory;TargetDirectory=$Plan.TargetDirectory;TargetConfig=$Plan.TargetConfig;SourceDataWriteTicks=(Get-Item -LiteralPath $Plan.SourceDisk).LastWriteTimeUtc.Ticks;DataLength=$sourceLock.Length;DataUuid=$Plan.DataUuid;DiskHash=(Get-FileHash -LiteralPath $stagedDisk -Algorithm SHA256).Hash}
        Write-TemplateStageManifest (Join-Path $stage 'transaction.json') $manifest
        $ready=$true
        return [pscustomobject]@{Directory=$stage;Manifest=$manifest}
    }finally{
        if($sourceLock){$sourceLock.Dispose()}
        if(-not $ready){Remove-TemplateStageDirectory $stage $Plan.TargetDirectory}
    }
}

function Complete-TemplateDiskStage {
    param($Stage,[scriptblock]$BeforeCommit,[scriptblock]$MarkAccountsPending)
    $manifest=$Stage.Manifest
    $targetRoot=[IO.Path]::GetFullPath($manifest.TargetDirectory)
    $vms=[IO.Path]::GetDirectoryName($targetRoot)
    $stageRoot=[IO.Path]::GetFullPath($Stage.Directory)
    if($manifest.Kind -cne 'DataDisk' -or $manifest.SourceIndex -eq $manifest.TargetIndex -or
       $targetRoot -ine (Join-Path $vms ('leidian'+$manifest.TargetIndex)) -or
       [IO.Path]::GetFullPath($manifest.SourceDirectory) -ine (Join-Path $vms ('leidian'+$manifest.SourceIndex)) -or
       [IO.Path]::GetDirectoryName($stageRoot) -ine $vms -or $manifest.Token -notmatch '^[0-9a-f]{32}$' -or
       [IO.Path]::GetFileName($stageRoot) -cne ('.codex-template-'+$manifest.TargetIndex+'-'+$manifest.Token)){
        throw 'Data-disk transaction paths do not match the exact source and target.'
    }
    foreach($path in @($vms,$stageRoot,$targetRoot,$manifest.SourceDirectory)){
        if(-not (Test-Path -LiteralPath $path -PathType Container) -or ((Get-Item -LiteralPath $path).Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'A data-disk transaction directory is missing or redirected.'}
    }
    $targetDisk=Join-Path $targetRoot 'data.vmdk';$stagedDisk=Join-Path $stageRoot 'data.vmdk';$journal=Join-Path $stageRoot 'transaction.json'
    foreach($path in @($targetDisk,$stagedDisk)){
        if((Test-Path -LiteralPath $path) -and ((Get-Item -LiteralPath $path).Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Data-disk replacement does not follow redirected files.'}
    }
    $null=& $BeforeCommit $manifest
    if(-not (Test-Path -LiteralPath $stagedDisk)){
        
        
        if($manifest.Phase -notin @('Replacing','Completed') -or -not (Test-Path -LiteralPath $targetDisk) -or
           (Get-FileHash -LiteralPath $targetDisk -Algorithm SHA256).Hash -cne $manifest.DiskHash){throw 'The prepared disk is missing and its completed replacement could not be verified.'}
    }else{
        if($manifest.Phase -notin @('Prepared','Replacing') -or (Get-Item -LiteralPath $stagedDisk).Length -ne $manifest.DataLength -or
           (Get-TemplateDiskDescriptor $stagedDisk).Uuid -ine $manifest.DataUuid){throw 'The prepared data disk could not be verified.'}
        $null=& $MarkAccountsPending $manifest
        $manifest.Phase='Replacing';Write-TemplateStageManifest $journal $manifest
        if(Test-Path -LiteralPath $targetDisk){[IO.File]::Replace($stagedDisk,$targetDisk,[NullString]::Value)}
        else{[IO.File]::Move($stagedDisk,$targetDisk)}
    }
    if((Get-Item -LiteralPath $targetDisk).Length -ne $manifest.DataLength -or (Get-TemplateDiskDescriptor $targetDisk).Uuid -ine $manifest.DataUuid){throw 'The replacement data disk could not be verified.'}
    $manifest.Phase='Completed';Write-TemplateStageManifest $journal $manifest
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

function Get-PendingTemplateStage {
    $vms=Join-Path ([IO.Path]::GetFullPath($Config.LdPlayerInstallPath)) 'vms'
    $stages=@(Get-ChildItem -LiteralPath $vms -Directory -Filter ('.codex-template-'+$InstanceIndex+'-*'))
    if($stages.Count -gt 1){throw 'Multiple unfinished disk copies exist for this target. Waiting without replacing anything.'}
    if(-not $stages.Count){return $null}
    $stagePath=$stages[0].FullName;$journal=Join-Path $stagePath 'transaction.json'
    if(-not (Test-Path -LiteralPath $journal)){throw 'An unfinished disk preparation needs inspection. The target disk was kept unchanged.'}
    $manifest=ConvertFrom-Json ([IO.File]::ReadAllText($journal))
    if($manifest.Kind -cne 'DataDisk'){throw 'An unfinished whole-instance replacement belongs to the earlier version. Disk-only recovery will not execute it.'}
    if($manifest.SourceIndex -ne $Config.RecoveryTemplateId -or $manifest.TargetIndex -ne $InstanceIndex -or $manifest.SourceIndex -eq $manifest.TargetIndex -or
       [IO.Path]::GetFullPath($manifest.SourceDirectory) -ine (Join-Path $vms ('leidian'+$Config.RecoveryTemplateId)) -or
       [IO.Path]::GetFullPath($manifest.TargetDirectory) -ine (Join-Path $vms ('leidian'+$InstanceIndex)) -or
       [IO.Path]::GetFullPath($manifest.TargetConfig) -ine (Join-Path $vms ('config\leidian'+$InstanceIndex+'.config')) -or
       $manifest.Token -notmatch '^[0-9a-f]{32}$' -or $stages[0].Name -cne ('.codex-template-'+$InstanceIndex+'-'+$manifest.Token) -or
       $manifest.DiskHash -notmatch '^[0-9a-fA-F]{64}$' -or $manifest.Phase -notin @('Prepared','Replacing','Completed')){throw 'Prepared disk transaction does not match this exact target. Nothing was replaced.'}
    foreach($path in @($stagePath,$manifest.SourceDirectory,$manifest.TargetDirectory)){
        if((Get-Item -LiteralPath $path).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Redirected disk transaction directories are unsupported.'}
    }
    return [pscustomobject]@{Directory=$stagePath;Manifest=$manifest}
}

function Get-TemplateAccountResetPath {
    return Join-Path $Config.RestoreStateDirectory ('template-accounts-'+$InstanceIndex+'.json')
}







function Resolve-LauncherRestoreBackup {
    param($Settings,[string]$Directory)
    $directory=[IO.Path]::GetFullPath($Directory)
    $files=@(Get-ChildItem -LiteralPath $directory -Filter '*.ldbk' -File | Sort-Object Name)
    if($Settings.RestoreBackupFile){
        $name=[string]$Settings.RestoreBackupFile
        if([IO.Path]::GetFileName($name) -cne $name -or [IO.Path]::GetExtension($name) -ine '.ldbk'){throw 'RestoreBackupFile must be the name of an .ldbk file beside this tool.'}
        $files=@($files|Where-Object{$_.Name -ieq $name})
    }
    if($files.Count -eq 0){throw 'No restore backup found. Put a nonempty .ldbk file beside the tool before starting.'}
    if($files.Count -gt 1){throw 'Several .ldbk backups were found. Select RestoreBackupFile in Settings before starting.'}
    if($files[0].Length -le 0){throw 'The selected .ldbk backup is empty.'}
    return $files[0].FullName
}

function Set-EmulatorRestoreRequired {
    param([string]$Reason)
    Request-NoRootReplacement -Reason $Reason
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

function Get-AndroidPackageInventory {
    param([datetime]$Deadline)
    $command='shell sh -c ''echo LAUNCHER_PM_BEGIN; echo LAUNCHER_PM_BOOT:$(getprop sys.boot_completed); pm list packages; r=$?; echo LAUNCHER_PM_STATUS:$r; echo LAUNCHER_PM_END'''
    $reply=(Invoke-Android $command -TimeoutSeconds (Get-CommandBudget $Deadline)) -join "`n"
    $lines=@($reply -split '\r?\n'|ForEach-Object{$_.Trim()}|Where-Object{$_})
    $begin=@($lines|Where-Object{$_ -ceq 'LAUNCHER_PM_BEGIN'});$end=@($lines|Where-Object{$_ -ceq 'LAUNCHER_PM_END'})
    if($begin.Count -ne 1 -or $end.Count -ne 1){return $null}
    $first=[array]::IndexOf($lines,'LAUNCHER_PM_BEGIN');$last=[array]::IndexOf($lines,'LAUNCHER_PM_END')
    if($last -le $first+3){return $null}
    $body=@($lines[($first+1)..($last-1)])
    if($body[0] -cne 'LAUNCHER_PM_BOOT:1' -or $body[-1] -cne 'LAUNCHER_PM_STATUS:0'){return $null}
    $installed=[Collections.Hashtable]::new([StringComparer]::Ordinal)
    foreach($line in $body[1..($body.Count-2)]){
        if($line -cmatch '^package:([A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)*)$'){$installed[$Matches[1]]=$true}
        else{return $null}
    }
    if(-not $installed.Count){return $null}
    return [pscustomobject]@{Installed=$installed}
}

function Get-RequiredPackagePathsBatch {
    param([string[]]$Packages,[datetime]$Deadline)
    $parts=@('echo LAUNCHER_PATH_BEGIN','echo LAUNCHER_PATH_BOOT:$(getprop sys.boot_completed)')
    foreach($package in $Packages){
        if($package -notmatch '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$'){throw 'Invalid required package name.'}
    }
    
    
    $parts+='for p in '+($Packages -join ' ')+'; do echo LAUNCHER_APP_BEGIN:$p; pm path $p; r=$?; echo LAUNCHER_APP_END:$p:$r; done'
    $parts+='echo LAUNCHER_PATH_END'
    $command="shell sh -c '"+($parts -join '; ')+"'"
    $reply=(Invoke-Android $command -TimeoutSeconds (Get-CommandBudget $Deadline)) -join "`n"
    $lines=@($reply -split '\r?\n'|ForEach-Object{$_.Trim()}|Where-Object{$_})
    $script:LastPackageReplySummary='lines='+$lines.Count+'; begin='+@($lines|Where-Object{$_ -ceq 'LAUNCHER_PATH_BEGIN'}).Count+'; end='+@($lines|Where-Object{$_ -ceq 'LAUNCHER_PATH_END'}).Count+'; boot='+(@($lines|Where-Object{$_ -like 'LAUNCHER_PATH_BOOT:*'}) -join ',')
    if(@($lines|Where-Object{$_ -ceq 'LAUNCHER_PATH_BEGIN'}).Count -ne 1 -or @($lines|Where-Object{$_ -ceq 'LAUNCHER_PATH_END'}).Count -ne 1){return $null}
    $first=[array]::IndexOf($lines,'LAUNCHER_PATH_BEGIN');$last=[array]::IndexOf($lines,'LAUNCHER_PATH_END')
    if($last -le $first+1 -or $lines[$first+1] -cnotmatch '^LAUNCHER_PATH_BOOT:(?:0|1)?$'){return $null}
    $bootReady=$lines[$first+1] -ceq 'LAUNCHER_PATH_BOOT:1'
    $cursor=$first+2;$missing=New-Object 'System.Collections.Generic.List[string]'
    foreach($package in $Packages){
        if($cursor -ge $last -or $lines[$cursor] -cne ('LAUNCHER_APP_BEGIN:'+$package)){return $null}
        $cursor++;$pathCount=0
        while($cursor -lt $last -and $lines[$cursor] -cmatch '^package:/.*\.apk$'){$pathCount++;$cursor++}
        $endPattern='^LAUNCHER_APP_END:'+ [regex]::Escape($package) + ':([01])$'
        if($cursor -ge $last -or $lines[$cursor] -cnotmatch $endPattern){return $null}
        $exitCode=[int]$Matches[1]
        if($pathCount -gt 0 -and $exitCode -ne 0){return $null}
        if($pathCount -eq 0){$missing.Add($package)}
        $cursor++
    }
    if($cursor -ne $last){return $null}
    
    
    if($missing.Count -gt 0 -and -not $bootReady){return $null}
    return [pscustomobject]@{Missing=$missing.ToArray();BootCompleted=$bootReady}
}

function Get-RequiredPackagePaths {
    param([string[]]$Packages,[datetime]$Deadline)
    $script:LastPackageCheckDetail=''
    $result=Get-RequiredPackagePathsBatch -Packages $Packages -Deadline $Deadline
    if($null -ne $result){return $result}
    Write-FlowStatus ('Incomplete batch package reply ('+$script:LastPackageReplySummary+'). Checking each required APK path directly; no missing app was assumed.')
    foreach($package in $Packages){
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped during package verification.')}
        try{
            $reply=(Invoke-Android ('shell pm path '+$package) -TimeoutSeconds (Get-CommandBudget $Deadline)) -join "`n"
            $lines=@($reply -split '\r?\n'|ForEach-Object{$_.Trim()}|Where-Object{$_})
            if(-not $lines.Count -or @($lines|Where-Object{$_ -cnotmatch '^package:/[^\r\n]+[.]apk$'}).Count){
                $script:LastPackageCheckDetail="Direct APK-path query for $package did not return a complete positive response. No missing app was assumed."
                return $null
            }
        }catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch [OperationCanceledException]{throw}
        catch{$script:LastPackageCheckDetail='Direct package response unavailable: '+$_.Exception.Message;return $null}
    }
    Write-FlowStatus 'All required apps were confirmed by their direct APK paths.'
    return [pscustomobject]@{Missing=@();BootCompleted=$null}
}

function Reset-PackageCheckRecovery {
    $script:PackageCheckFailureCount=0
    $script:PackageCheckRecoveryCount=0
    $script:PackageCheckRestartPending=$false
}

function New-PackageCheckRestartError {
    $failure=[InvalidOperationException]::new('Package checks reached their failure limit. A new-instance replacement is pending.')
    $failure.Data['PackageCheckUnavailable']=$true
    $failure.Data['InstanceReplacementRequired']=$true
    return $failure
}

function Register-PackageCheckFailure {
    $limit=2;if($Config.PackageCheckFailuresBeforeRestart){$limit=[int]$Config.PackageCheckFailuresBeforeRestart}
    $script:PackageCheckFailureCount=1+[int]$script:PackageCheckFailureCount
    Write-FlowStatus "Installed-package verification did not pass ($($script:PackageCheckFailureCount)/$limit)."
    if($script:PackageCheckFailureCount -lt $limit){return}
    $script:PackageCheckFailureCount=0
    $script:RequiredAppsCheckedKey=$null
    $script:PackageCheckRestartPending=$false;$script:PendingInstanceReplacement=$true
    Write-FlowStatus 'Package checks reached their limit. Queuing instance replacement.'
    throw (New-PackageCheckRestartError)
}

function Confirm-EmulatorStartupAdb {param([int]$BootIdentity) Confirm-NoRootAdb -BootIdentity $BootIdentity}

function Invoke-PackageCheckRecovery {
    param($Failure)
    Write-FlowStatus ('Package check unavailable: '+$Failure.Message)
    try{
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before package-check recovery.')}
        $script:PendingInstanceReplacement=$true
        Invoke-InstanceReplacement
    }
    catch [System.Management.Automation.PipelineStoppedException]{throw}
    catch [OperationCanceledException]{throw}
    catch{if($_.Exception.Data['RestoreRequired']){throw};Write-FlowStatus ('Package-check recovery will retry without opening game apps: '+$_.Exception.Message)}
    Write-FlowStatus 'Waiting for Android package verification. No game app will be opened or restarted during this wait.'
    return 'WaitingForPackages'
}

function Get-RestoreTargetInfo {
    param([int]$Id,[switch]$AllowMissing)
    $listing=Invoke-Ld -Arguments @('list2')
    foreach($line in ($listing -split '\r?\n')){
        if($line.Trim() -match '^(\d+),(.*?),(-?\d+),(-?\d+),([01]),(-?\d+),(-?\d+)(?:,(\d+),(\d+),(\d+))?$' -and [int]$Matches[1] -eq $Id){
            return [pscustomobject]@{Id=$Id;Name=$Matches[2];Running=($Matches[5] -eq '1' -or [long]$Matches[3] -gt 0 -or [long]$Matches[4] -gt 0 -or [int]$Matches[6] -gt 0 -or [int]$Matches[7] -gt 0)}
        }
    }
    if($AllowMissing){
        
        foreach($line in ($listing -split '\r?\n')){
            if($line.Trim() -match '^(\d+),(.*?),(-?\d+),(-?\d+),([01]),(-?\d+),(-?\d+)(?:,(\d+),(\d+),(\d+))?$' -and [int]$Matches[1] -eq $Config.RecoveryTemplateId){return $null}
        }
        throw 'Instance inventory could not confirm the template. No target was assumed missing.'
    }
    throw "LDPlayer $Id is missing from the instance inventory. No other instance will be replaced."
}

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
            
            throw 'Instance replacement queue could not be verified. Waiting without starting another replacement.'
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
            if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Stopped before instance replacement.')}
            $held=$false
            try{
                try{$held=$mutex.WaitOne(1000)}catch [Threading.AbandonedMutexException]{$held=$true}
                if($held){
                    $all=@(Get-RestoreQueueRecords)
                    $active=@($all|Where-Object{$_.Phase -in @('Granted','Restoring')})
                    $activeIds=@($active|ForEach-Object{[int]$_.InstanceId})
                    $waiting=@($all|Where-Object{$_.Phase -eq 'Waiting' -and [int]$_.InstanceId -notin $activeIds}|Sort-Object InstanceId,RequestedTicks)
                    $limit=Get-InstanceReplacementLimit $Config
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

function Get-InstanceReplacementLimit {
    param($Settings=$Config)
    $value=$Settings.MaxReplacingInstances
    if(-not $value){$value=$Settings.MaxRestoringInstances}
    if(-not $value){$value=1}
    return [math]::Max(1,[int]$value)
}

function Exit-EmulatorRestoreSlot {
    if($script:RestoreQueueRecord -and (Test-RestoreProcessAlive -ProcessId $script:RestoreQueueRecord.NativePid -StartTicks $script:RestoreQueueRecord.NativeStartTicks)){return}
    if($script:RestoreQueuePath -and (Test-Path -LiteralPath $script:RestoreQueuePath)){Remove-Item -LiteralPath $script:RestoreQueuePath -Force -ErrorAction SilentlyContinue}
    $script:RestoreQueuePath=$null;$script:RestoreQueueRecord=$null
}

function Invoke-LdPlayerRestoreCommand {
    param([string]$BackupPath)
    $sourceLock=[IO.File]::Open($BackupPath,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    $process=$null
    try{
        $info=New-Object Diagnostics.ProcessStartInfo
        $info.FileName=$Config.LdConsolePath
        $info.Arguments=(@('restore','--index',"$InstanceIndex",'--file',$BackupPath)|ForEach-Object{ConvertTo-NativeArgument $_}) -join ' '
        $info.WorkingDirectory=$Config.LdPlayerInstallPath;$info.UseShellExecute=$false;$info.CreateNoWindow=$true
        $info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
        $script:RestoreQueueRecord.Phase='Restoring'
        Write-RestoreQueueRecord -Path $script:RestoreQueuePath -Record $script:RestoreQueueRecord
        $process=New-Object Diagnostics.Process;$process.StartInfo=$info
        if(-not $process.Start()){throw 'The LDPlayer restore command did not start.'}
        $script:RestoreQueueRecord.NativePid=$process.Id;$script:RestoreQueueRecord.NativeStartTicks=$process.StartTime.ToUniversalTime().Ticks
        Write-RestoreQueueRecord -Path $script:RestoreQueuePath -Record $script:RestoreQueueRecord
        $stdout=$process.StandardOutput.ReadToEndAsync();$stderr=$process.StandardError.ReadToEndAsync()
        
        while(-not $process.WaitForExit(1000)){}
        $output=$stdout.GetAwaiter().GetResult();$errorText=$stderr.GetAwaiter().GetResult()
        if($output.Trim()){Write-FlowStatus ($output.Trim())}
        if($process.ExitCode -ne 0 -or $errorText.Trim() -or ($output+"`n"+$errorText) -match '(?im)^\s*(error\b|failed\b|failure\b|fatal\b|exception\b|invalid\b|cannot\b|can\x27t\b|not supported\b|restore\s+(failed|error)\b|(-1|-2)\s*$|错误|失败|失敗)'){
            throw 'LDPlayer reported a restore failure. The instance will stay in the recovery loop.'
        }
    }finally{if($process){$process.Dispose()};$sourceLock.Dispose()}
}

function Invoke-PendingEmulatorRestore {
    if(-not $script:PendingEmulatorRestore){return}
    Assert-PoolSetupTurn
    $script:PendingRecoveryReason=[string]$script:PendingEmulatorRestore
    $script:PendingInstanceReplacement=$true
    Invoke-InstanceReplacement
}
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






























function Wait-NextGameCheck {
    param([long]$PreviousPassStarted)
    $delay = [double]$Config.GameCheckInterval
    if ($PreviousPassStarted -gt 0) {
        $elapsed = ([Diagnostics.Stopwatch]::GetTimestamp() - $PreviousPassStarted) / [double][Diagnostics.Stopwatch]::Frequency
        $delay = [math]::Max(1, $Config.GameCheckInterval - $elapsed)
    }
    Start-Sleep -Milliseconds ([int][math]::Ceiling($delay * 1000))
    return [Diagnostics.Stopwatch]::GetTimestamp()
}





function Wait-LauncherInGame {
    Write-FlowStatus "Waiting for the join marker (up to $($Config.GameJoinTimeout)s)..."
    $deadline=[datetime]::UtcNow.AddSeconds($Config.GameJoinTimeout);$disconnectReads=0;$readWarning=$false
    while([datetime]::UtcNow -lt $deadline){
        try{$state=Get-LauncherSetupSessionState -Deadline $deadline}
        catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch [OperationCanceledException]{throw}
        catch{
            if(-not $_.Exception.Data['GameStatusReadFailed']){throw}
            if(-not $readWarning){Write-FlowStatus 'Waiting for readable game status within the existing join timeout.';$readWarning=$true}
            $remaining=($deadline-[datetime]::UtcNow).TotalSeconds
            if($remaining -gt 0){Wait-FlowPause ([int][math]::Min([math]::Max(1,$Config.PollInterval),[math]::Ceiling($remaining)))}
            continue
        }
        if($state -eq 'InGame'){Reset-FlowStageTimeout -Stage Game;Reset-JoinedAppCrashCount;Write-FlowStatus 'Game readiness confirmed, including the configured loading-completion marker.';return}
        if($state -eq 'Minimized'){Restore-GameAppWindow -Deadline $deadline;continue}
        if($state -eq 'Crashed'){throw (New-AppCrashError $Config.GamePackage)}
        if($state -eq 'Closed'){throw 'Android confirmed the game app closed while joining.'}
        if($state -eq 'Blocked'){throw 'The game reported an account/access/kick error.'}
        if($state -eq 'Disconnected'){$disconnectReads++}else{$disconnectReads=0}
        if($disconnectReads -ge 2){throw 'The game disconnected while joining.'}
        Wait-FlowPause ([math]::Max(1,$Config.PollInterval))
    }
    throw [TimeoutException]::new("Game entry was not confirmed within $($Config.GameJoinTimeout) seconds. Restarting the affected app if Android responds.")
}

function Request-MonitorQuickRecovery {
    param([string]$Package=$Config.GamePackage,$Failure,[switch]$HealthOnly,[switch]$EmulatorOnly,[switch]$EmulatorUnresponsive)
    if($script:PoolRole -ne 'Monitor'){throw 'Quick monitor recovery belongs only to the monitor worker.'}
    if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Tool stopped before monitor cleanup.')}
    if($Failure -and $Failure.Data['InstanceInventoryUnavailable']){return $false}
    if($Failure -and $Failure.Data['GamePackage']){$Package=[string]$Failure.Data['GamePackage']}
    if($Config.GamePackages -cnotcontains $Package){$Package=$Config.GamePackage}
    $responsive=$false
    if(-not $EmulatorUnresponsive){$responsive=Test-EmulatorResponsive -InstanceInfo $script:CurrentEmulatorInstance}
    if($HealthOnly -and $responsive){
        $script:PoolPendingRecovery=$null
        Write-FlowStatus 'Android is responding. Keeping the app open after the unavailable status read; the monitor will check again normally.'
        return $false
    }
    $kind=if(-not $responsive){'Emulator'}elseif(-not $EmulatorOnly){'App'}else{''}
    $script:PoolPendingRecovery=@{Package=$Package;EmulatorOnly=([bool]$EmulatorOnly -or -not $responsive);HealthOnly=$false;CloseRequested=$kind}
    if($script:PoolAppState){
        foreach($app in $script:PoolAppState.Apps){
            if($kind -eq 'Emulator' -or $app.Config.GamePackage -ceq $Package){$app.Ready=$false;if($kind -eq 'Emulator'){$app.Confirmed=$false}}
        }
    }
    if(-not $kind){return $true}
    if($kind -eq 'App' -and $Failure -and $Failure.Data['AppAlreadyClosed']){
        Write-FlowStatus 'The app was already observed closed. Queuing its next setup turn without another close command.'
        return $true
    }
    try{
        if($kind -eq 'Emulator'){
            Set-EmulatorLiveObservation -EmulatorState CloseRequested
            Write-FlowStatus 'Monitor: Android/ADB is not responding. Sending LDPlayer close; startup and recovery will wait for a setup worker.'
            $reply=Invoke-Ld -Arguments @('quit','--index',"$InstanceIndex")
        }else{
            Set-EmulatorLiveObservation -AppState CloseRequested -Package $Package
            Write-FlowStatus "Monitor: closing $Package now. Reopening and rejoining will wait for a setup worker."
            $reply=Invoke-Ld -Arguments @('killapp','--index',"$InstanceIndex",'--packagename',$Package)
            if($reply -match '(?i)(device.*not found|device offline|cannot connect|error: closed|no devices/emulators found)'){throw [TimeoutException]::new('ADB is unavailable during the monitor close command.')}
        }
        
        
    }catch [System.Management.Automation.PipelineStoppedException]{throw}
    catch{
        if(Test-FlowStopRequested){throw [OperationCanceledException]::new('Tool stopped during monitor cleanup.')}
        $adbUnavailable=$_.Exception.Data['LdCommandTimedOut'] -or $_.Exception -is [TimeoutException] -or $_.Exception.Message -match '(?i)(device.*not found|device offline|cannot connect|error: closed|no devices/emulators found)'
        if($kind -eq 'App' -and $adbUnavailable){
            $null=Request-MonitorQuickRecovery -Package $Package -EmulatorUnresponsive
        }else{Write-FlowStatus 'The monitor close command could not finish. The emulator remains queued; its setup worker will inspect the current state.'}
    }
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
        $null=Invoke-HybridBothAppVpnRecovery -Instance $instance -Apps $apps
        $script:RecoveryScope='VPN';Ensure-SessionVpn;$script:RecoveryScope='Game'
        if($script:PoolPendingRecovery){$pending=$script:PoolPendingRecovery;if($apps.ContainsKey([string]$pending.Package)){$apps[[string]$pending.Package].Ready=$false};$script:PoolPendingRecovery=$null}
    }
    $groupSetup=[bool]$base.LauncherServerGroup -and $script:PoolRole -eq 'Setup'
    try{
        do{
        foreach($package in $base.GamePackages){
            $Config=$base.Clone();$Config.GamePackage=$package;$Config.LauncherPackage=$package;$script:PoolActivePackage=$package
            $app=$apps[$package];$watch=[Diagnostics.Stopwatch]::StartNew()
            if($groupSetup -and $app.Ready){continue}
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

function Initialize-RepairNotificationReader {
    if (-not ('LauncherLdRepairUi' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public sealed class LauncherLdRepairWindow {
    public IntPtr Handle;
    public int ProcessId;
    public string Title;
    public string Text;
    public string ClassName;
}
public static class LauncherLdRepairUi {
    private delegate bool EnumProc(IntPtr window, IntPtr data);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc callback, IntPtr data);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr parent, EnumProc callback, IntPtr data);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern int GetWindowText(IntPtr window, StringBuilder text, int size);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern int GetClassName(IntPtr window, StringBuilder text, int size);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern IntPtr SendMessageTimeout(IntPtr window, uint message, IntPtr size, StringBuilder text, uint flags, uint timeout, out IntPtr result);
    [DllImport("user32.dll", SetLastError=true)] private static extern bool PostMessage(IntPtr window, uint message, IntPtr a, IntPtr b);
    public static LauncherLdRepairWindow[] Find(int processId) {
        var found = new List<LauncherLdRepairWindow>();
        EnumWindows(delegate(IntPtr window, IntPtr unused) {
            uint pid; GetWindowThreadProcessId(window, out pid);
            if ((processId > 0 && pid != processId) || !IsWindowVisible(window)) return true;
            var title = new StringBuilder(512); GetWindowText(window, title, title.Capacity);
            if (!String.Equals(title.ToString().Trim(), "LDRepairer", StringComparison.OrdinalIgnoreCase)) return true;
            var labels = new List<string>();
            EnumChildWindows(window, delegate(IntPtr child, IntPtr ignored) {
                var label = new StringBuilder(4096); IntPtr result;
                SendMessageTimeout(child, 0x000D, new IntPtr(label.Capacity), label, 0x0002, 150, out result);
                if (label.Length > 0) labels.Add(label.ToString());
                return true;
            }, IntPtr.Zero);
            var className = new StringBuilder(512); GetClassName(window, className, className.Capacity);
            found.Add(new LauncherLdRepairWindow { Handle=window, ProcessId=(int)pid, Title=title.ToString(), Text=String.Join(" ", labels.ToArray()), ClassName=className.ToString() });
            return true;
        }, IntPtr.Zero);
        return found.ToArray();
    }
    public static bool Close(IntPtr window, int expectedProcessId) {
        uint pid; GetWindowThreadProcessId(window, out pid);
        var title = new StringBuilder(512); GetWindowText(window, title, title.Capacity);
        if (pid != expectedProcessId || !String.Equals(title.ToString().Trim(), "LDRepairer", StringComparison.OrdinalIgnoreCase)) return false;
        bool posted = PostMessage(window, 0x0112, new IntPtr(0xF060), IntPtr.Zero);
        GetWindowThreadProcessId(window, out pid);
        if (pid == expectedProcessId) posted = PostMessage(window, 0x0010, IntPtr.Zero, IntPtr.Zero) || posted;
        return posted;
    }
    public static bool StillOpen(IntPtr window, int expectedProcessId) {
        uint pid; GetWindowThreadProcessId(window, out pid);
        return pid == expectedProcessId && IsWindowVisible(window);
    }
}
'@
    }
}

function Get-RepairCompletionMessage {
    param([string]$Text)
    $textLine=$Text -replace '\s+',' '
    if ($textLine -match '(?i)\bThe fix was complete(?:[.,]?\s*please try again[.]?)?(?:\s*Contact us if the fix failed[.]?)?') { return $Matches[0] }
    return ''
}

function Get-RepairCandidateWindows {
    param([int]$RepairerProcessId)
    return [LauncherLdRepairUi]::Find($RepairerProcessId)
}

function Get-RepairNotificationOwners {
    param([string]$FilePath)
    $directory=[IO.Path]::GetDirectoryName($FilePath)
    foreach ($window in @(Get-RepairCandidateWindows -RepairerProcessId 0)) {
        try {
            $owner=Get-Process -Id $window.ProcessId -ErrorAction Stop
            
            if ([IO.Path]::GetDirectoryName($owner.Path) -ieq $directory -and
                [IO.Path]::GetFileName($owner.Path) -in @('dnrepairer.exe','dnplayer.exe','ldplayer.exe','ldmultiplayer.exe','dnmultiplayer.exe','dnmultiplayerex.exe')) { $owner }
        } catch { }
    }
}

function Get-RepairNotificationWindows {
    param([int]$RepairerProcessId)
    if ($null -eq $script:RepairNotificationFirstSeen) { $script:RepairNotificationFirstSeen=@{} }
    foreach ($window in @(Get-RepairCandidateWindows -RepairerProcessId $RepairerProcessId)) {
        $message=Get-RepairCompletionMessage -Text $window.Text
        if (-not $message) {
            
            
            $unrecognized=$window.Text -replace '(?i)\b(LDRepairer|Restart|Close)\b|[x\u00d7\u2715\u2716]',''
            if ($unrecognized.Trim()) { continue }
            $key="$($window.ProcessId):$($window.Handle)"
            if (-not $script:RepairNotificationFirstSeen.ContainsKey($key)) {
                $script:RepairNotificationFirstSeen[$key]=[datetime]::UtcNow
                continue
            }
            if (([datetime]::UtcNow-$script:RepairNotificationFirstSeen[$key]).TotalSeconds -lt 0.5) { continue }
            $message="LDRepairer notification detected (body text is unavailable; window class: $($window.ClassName)). Closing the notification."
        }
        if ($message) { [pscustomobject]@{Handle=$window.Handle;ProcessId=$RepairerProcessId;Message=$message} }
    }
}

function Close-RepairNotificationWindow {
    param($Window)
    if (-not [LauncherLdRepairUi]::Close($Window.Handle,$Window.ProcessId)) { throw 'The repair completion window could not be closed yet.' }
}

function Test-RepairNotificationWindowOpen {
    param($Window)
    return [LauncherLdRepairUi]::StillOpen($Window.Handle,$Window.ProcessId)
}

function Get-RunningLdRepairers {
    param([string]$FilePath)
    foreach ($item in @(Get-Process -Name 'dnrepairer' -ErrorAction SilentlyContinue)) {
        try { if ($item.Path -ieq $FilePath) { $item } } catch { }
    }
}

function Invoke-RepairNotificationWorker {
    param([string]$FilePath,[int]$Id,[string]$LogPath,[bool]$WaitOnly)
    Initialize-RepairNotificationReader
    $process=$null
    $announced=@{}
    $closeRequested=@{}
    $closeAttempts=@{}
    $script:RepairNotificationFirstSeen=@{}
    $idleSince=$null
    try {
        if (-not $WaitOnly) {
            
            
            $info=New-Object Diagnostics.ProcessStartInfo
            $info.FileName=$FilePath
            $info.Arguments="cmd=fixError|playerid=$Id|errorcode=10|subcode=0|reportid={$([guid]::NewGuid())}|vtstate=2"
            $info.WorkingDirectory=[IO.Path]::GetDirectoryName($FilePath)
            $info.UseShellExecute=$false
            $info.CreateNoWindow=$true
            $info.EnvironmentVariables['QT_ACCESSIBILITY']='1'
            $process=New-Object Diagnostics.Process
            $process.StartInfo=$info
            if (-not $process.Start()) { throw "LDPlayer repair could not start for instance $Id." }
        }
        do {
            $running=@(@(Get-RunningLdRepairers -FilePath $FilePath)+@(Get-RepairNotificationOwners -FilePath $FilePath) | Sort-Object Id -Unique)
            foreach ($repairer in $running) {
                foreach ($window in @(Get-RepairNotificationWindows -RepairerProcessId $repairer.Id)) {
                    $key="$($window.ProcessId):$($window.Handle)"
                    if (-not $announced.ContainsKey($key)) {
                        [IO.File]::AppendAllText($LogPath,"LDRepairer: $($window.Message)`r`n",[Text.Encoding]::UTF8)
                        $announced[$key]=$true
                    }
                    
                    $closeRequested[$key]=$window
                    $closeAttempts[$key]=1+[int]$closeAttempts[$key]
                    try { Close-RepairNotificationWindow -Window $window }
                    catch {
                        if (-not $announced.ContainsKey('error:'+$key)) {
                            [IO.File]::AppendAllText($LogPath,"LDRepairer: Could not close the notification yet. Retrying. $($_.Exception.Message)`r`n",[Text.Encoding]::UTF8)
                            $announced['error:'+$key]=$true
                        }
                    }
                    if ($closeAttempts[$key] -eq 5 -and (Test-RepairNotificationWindowOpen -Window $window)) {
                        [IO.File]::AppendAllText($LogPath,"LDRepairer: Notification is still visible after five Close requests. Retrying; PID $($window.ProcessId), window $($window.Handle).`r`n",[Text.Encoding]::UTF8)
                    }
                }
            }
            foreach ($key in @($closeRequested.Keys)) {
                if (-not (Test-RepairNotificationWindowOpen -Window $closeRequested[$key])) {
                    [IO.File]::AppendAllText($LogPath,"LDRepairer: Notification closed.`r`n",[Text.Encoding]::UTF8)
                    $closeRequested.Remove($key)
                }
            }
            if (($process -and -not $process.HasExited) -or $running.Count -gt 0) { $idleSince=$null }
            elseif ($null -eq $idleSince) { $idleSince=[datetime]::UtcNow }
            if ($process -and -not $process.HasExited) { $null=$process.WaitForExit(500) }
            else { Start-Sleep -Milliseconds 500 }
        } while ($null -eq $idleSince -or ([datetime]::UtcNow-$idleSince).TotalSeconds -lt 0.5)
        if ($process -and $process.ExitCode -ne 0) { throw "LDPlayer repair for instance $Id exited with code $($process.ExitCode)." }
    }
    finally { if ($process) { $process.Dispose() } }
}

function Write-RepairWorkerMessages {
    param([string]$LogPath,[ref]$PrintedLines)
    try { $contents=[IO.File]::ReadAllText($LogPath) } catch { return }
    
    $lines=@($contents -split '\r?\n')
    for ($i=$PrintedLines.Value; $i -lt $lines.Count-1; $i++) {
        Write-Host $lines[$i]
        $PrintedLines.Value=$i+1
    }
}

function Invoke-NativeLdPlayerRepair {
    param([string]$FilePath,[int]$Id,[switch]$WaitOnly)
    $directory=Join-Path ([IO.Path]::GetTempPath()) ('launcher-ldrepair-'+[guid]::NewGuid().ToString('N'))
    $null=New-Item -ItemType Directory -Path $directory
    $helperPath=Join-Path $directory 'repair-worker.ps1'
    $logPath=Join-Path $directory 'notification.txt'
    $names=@('Initialize-RepairNotificationReader','Get-RepairCompletionMessage','Get-RepairCandidateWindows','Get-RepairNotificationOwners','Get-RepairNotificationWindows','Close-RepairNotificationWindow','Test-RepairNotificationWindowOpen','Get-RunningLdRepairers','Invoke-RepairNotificationWorker')
    $definitions=foreach ($name in $names) { 'function '+$name+" {`r`n"+(Get-Command $name -CommandType Function).Definition+"`r`n}" }
    $settings=@{FilePath=$FilePath;Id=$Id;LogPath=$logPath;WaitOnly=[bool]$WaitOnly} | ConvertTo-Json -Compress
    $helper='$ErrorActionPreference=''Stop'''+"`r`n"+($definitions -join "`r`n")+"`r`n"+'$settings=ConvertFrom-Json '+"'"+$settings.Replace("'","''")+"'`r`n"
    $helper+=@'
try {
    Invoke-RepairNotificationWorker -FilePath $settings.FilePath -Id $settings.Id -LogPath $settings.LogPath -WaitOnly $settings.WaitOnly
    exit 0
} catch {
    [IO.File]::AppendAllText($settings.LogPath,('Repair stopped: '+$_.Exception.Message+"`r`n"),[Text.Encoding]::UTF8)
    exit 1
}
'@
    [IO.File]::WriteAllText($helperPath,$helper,[Text.Encoding]::UTF8)
    [IO.File]::WriteAllText($logPath,'',[Text.Encoding]::UTF8)
    $command="& ([scriptblock]::Create([IO.File]::ReadAllText('"+$helperPath.Replace("'","''")+"')))"
    $info=New-Object Diagnostics.ProcessStartInfo
    $info.FileName=Get-LauncherPowerShellPath
    $info.Arguments='-NoProfile -STA -WindowStyle Hidden -EncodedCommand '+[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    $info.WorkingDirectory=[IO.Path]::GetDirectoryName($FilePath)
    
    $info.UseShellExecute=$true
    $info.Verb='runas'
    $info.WindowStyle=[Diagnostics.ProcessWindowStyle]::Hidden
    $process=New-Object Diagnostics.Process
    $process.StartInfo=$info
    $started=$false
    $printed=0
    try {
        try { $started=$process.Start() }
        catch { throw [InvalidOperationException]::new("Allow the Windows administrator prompt for LDPlayer repair. The main loop has not started. $($_.Exception.Message)",$_.Exception) }
        if (-not $started) { throw 'LDPlayer repair worker could not start. The main loop has not started.' }
        while (-not $process.WaitForExit(1000)) { Write-RepairWorkerMessages -LogPath $logPath -PrintedLines ([ref]$printed) }
        Write-RepairWorkerMessages -LogPath $logPath -PrintedLines ([ref]$printed)
        if ($process.ExitCode -ne 0) { throw 'LDPlayer repair did not finish successfully. The main loop has not started. See the repair message above.' }
    }
    finally {
        if (-not $started -or $process.HasExited) {
            Remove-Item -LiteralPath $helperPath,$logPath -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $directory -ErrorAction SilentlyContinue
        }
        $process.Dispose()
    }
}

function Wait-ForLdPlayerRepairers {
    if (Get-Process -Name 'dnrepairer' -ErrorAction SilentlyContinue) {
        Write-Host 'Waiting for the existing LDPlayer repairer and closing its completion notification...'
        Invoke-NativeLdPlayerRepair -FilePath (Join-Path $Config.LdPlayerInstallPath 'dnrepairer.exe') -Id -1 -WaitOnly
    }
}


function Invoke-StartupRepairPolicy {if($Config.LauncherVpnOnly){Write-Host 'VPN only: connect PIA; reopen closed emulators; retry VPN until connected.';return};Write-Host 'Offline backups ready. Root OFF; Roblox endpoint and join marker enabled.'}

function Repair-AllInstancesBeforeMainLoop {
    if(@(Get-PendingInstanceReplacements $Config).Count){Write-Host 'An instance replacement is pending. Skipping startup repair until its registration is completed.';return}
    $inventory=Get-BootInventory -Settings $Config
    if (@($inventory.Values | Where-Object {$_.ProcessId -gt 0}).Count -gt 0) {
        Write-Host 'An LDPlayer instance is already running. Skipping startup repair and continuing to the main loop.'
        return
    }
    $ids=@($inventory.Keys | Where-Object {$Config.ExcludedLdPlayerIds -notcontains [int]$_} | Sort-Object)
    if($Config.RecoveryMode -eq 'Template'){
        $ids=@($ids|Where-Object{
            $InstanceIndex=[int]$_
            -not (Get-PendingTemplateStage)
        })
    }
    if ($ids.Count -eq 0) { Write-Host 'No included LDPlayer instances need startup repair.'; return }
    $repairPath=Join-Path $Config.LdPlayerInstallPath 'dnrepairer.exe'
    if (-not (Test-Path -LiteralPath $repairPath -PathType Leaf)) { throw "LDPlayer repair tool is missing: $repairPath" }
    $repairFile=Get-Item -LiteralPath $repairPath
    if ($repairFile.VersionInfo.FileVersion -ne '9.5.19.0') { throw 'The recorded repair command is verified for LDPlayer 9.5.19.0. The installed repair tool is another version.' }
    if ((Get-AuthenticodeSignature -LiteralPath $repairPath).Status -ne 'Valid') { throw 'The LDPlayer repair tool signature could not be verified.' }
    Write-Host "Startup repair will process $($ids.Count) included instances in ID order."
    Wait-ForLdPlayerRepairers
    foreach ($id in $ids) {
        if (Test-FlowStopRequested) {Write-Host 'Stop requested. Skipping the remaining startup repairs.';return}
        
        
        $inventory=Get-BootInventory -Settings $Config
        if (@($inventory.Values | Where-Object {$_.ProcessId -gt 0}).Count -gt 0) {
            Write-Host 'An LDPlayer instance started during preflight. Skipping the remaining startup repairs.'
            return
        }
        Write-Host "Running LDPlayer repair for instance $id..."
        Invoke-NativeLdPlayerRepair -FilePath $repairPath -Id $id
        
        
        Start-Sleep -Seconds ([math]::Max(1,$Config.InstanceRelaunchDelay))
        Invoke-Ld -Arguments @('quit','--index',"$id") | Out-Null
        $deadline=[datetime]::UtcNow.AddSeconds($Config.LdPlayerOpenTimeout)
        do {
            $inventory=Get-BootInventory -Settings $Config
            if (-not $inventory.ContainsKey([int]$id) -or $inventory[[int]$id].ProcessId -le 0) { break }
            Start-Sleep -Seconds ([math]::Max(1,$Config.PollInterval))
        } while ([datetime]::UtcNow -lt $deadline)
        if ($inventory.ContainsKey([int]$id) -and $inventory[[int]$id].ProcessId -gt 0) { throw "LDPlayer $id did not finish closing after repair. The main loop has not started." }
        Write-Host "LDPlayer repair process finished for instance $id."
    }
    Wait-ForLdPlayerRepairers
    Write-Host 'Startup repair processes have all finished. Starting the main loop.'
}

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
        if($Role -eq 'Setup'){
            if(Complete-HybridHealthySetup $Record){return 'Monitoring'}
            Enter-EmulatorLoadingSlot
            Reset-HybridAppRecoveryTimers
        }
        if($Role -eq 'Monitor' -and (Test-EmulatorPoolReplacementQueued $Record)){Assert-PoolSetupTurn}
        $status=Invoke-WorkerWithInstanceReplacement
        if($status -in @('WaitingForData','Monitoring','Retired')){return [string]$status}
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
    param($Workers)
    if(@($Workers|Where-Object{$_.Task}).Count){Start-Sleep -Milliseconds 100;return}
    
    
    $deadline=[datetime]::UtcNow.AddSeconds(3)
    while([datetime]::UtcNow -lt $deadline){
        if(Test-FlowStopRequested){return}
        Start-Sleep -Milliseconds 100
    }
}

function Start-EmulatorPoolTurn {
    param($Worker,$Record,$Settings)
    if($Worker.Task -or $Record.BusyRole){throw 'An emulator is already owned by a worker.'}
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
    if(-not $Worker.Task -or -not $Worker.Handle.IsCompleted){return $false}
    $record=$Worker.Record;$status='NeedsSetup'
    try{
        $values=@($Worker.Task.EndInvoke($Worker.Handle))
        Write-EmulatorPoolTurnMessages $Worker
        if(-not $Worker.ErrorSeen){
            $statuses=@($values|ForEach-Object{[string]$_}|Where-Object{$_ -in @('NeedsSetup','Monitoring','WaitingForData','Retired')})
            if($statuses.Count){$status=$statuses[-1]}
            elseif(-not $Worker.StopReason -and -not (Test-FlowStopRequested)){Write-Host "[LDPlayer $($record.Id)] Worker returned no completed turn; setup will retry."}
        }
    }catch{
        if(-not $Worker.StopReason -and -not (Test-FlowStopRequested)){Write-Host ("[LDPlayer $($record.Id)] Worker turn will retry: "+$_.Exception.Message)}
    }finally{
        $record.Status=$status;$record.BusyRole=''
        if($status -in @('Monitoring','Retired')){$record.StartupReplacementPriority=$false}
        $delay=[math]::Max(1,[int]$Settings.GameCheckInterval)
        if($status -eq 'NeedsSetup'){$delay=[math]::Max(1,[int]$Settings.RetryDelay)}
        $record.NextCheckAt=[datetime]::UtcNow.AddSeconds($delay)
        $Worker.Task.Dispose();$Worker.Task=$null;$Worker.Handle=$null;$Worker.Record=$null
    }
    return $true
}

function Sync-EmulatorPoolReplacementRecords {
    param($Settings,[object[]]$Records)
    foreach($record in $Records){
        if($record.Proxy.Name -notmatch '^LDPlayer-(\d+)$'){throw 'An emulator worker assignment has an invalid replacement ID.'}
        $newId=[int]$Matches[1]
        if($record.Id -eq $newId){continue}
        if(@($Records|Where-Object{$_ -ne $record -and $_.Id -eq $newId}).Count){throw 'A replacement ID is already assigned to another emulator record.'}
        $oldId=$record.Id;$record.Id=$newId
        $record.Config.LdPlayerIds=@($Settings.LdPlayerIds)
        $record.Config.ExcludedLdPlayerIds=@($Settings.ExcludedLdPlayerIds)
        Write-Host "Worker-pool assignment moved from LDPlayer $oldId to $newId."
    }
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

function Get-EmulatorReplacementStatus {
    param($Settings,$Records,$State)
    $paths=Get-InstanceReplacementPaths $Settings
    if(-not $paths){return @()}
    if(-not $State.ReplacementCache){$State.ReplacementCache=@{}}
    if(-not $State.NextReplacementRead -or $State.NextReplacementRead -le [datetime]::UtcNow){
        $State.NextReplacementRead=[datetime]::UtcNow.AddSeconds(1)
        try{
            $historyStamp='absent'
            if([IO.File]::Exists($paths.History)){$historyFile=Get-Item -LiteralPath $paths.History;$historyStamp="$($historyFile.LastWriteTimeUtc.Ticks)|$($historyFile.Length)"}
            if($State.ReplacementHistoryStamp -cne $historyStamp){
                $State.ReplacementHistory=Read-InstanceReplacementHistory $Settings
                $State.ReplacementSuccessors=New-InstanceReplacementSuccessorIndex $State.ReplacementHistory
                $State.ReplacementHistoryStamp=$historyStamp
            }
        }catch{if(-not $State.ReplacementHistory){$State.ReplacementHistory=@{};$State.ReplacementSuccessors=@{}}}
        $ids=@($Records|ForEach-Object{[int]$_.Id})
        foreach($id in @($State.ReplacementCache.Keys)){if($ids -notcontains $id){$State.ReplacementCache.Remove($id)}}
        foreach($record in $Records){
            $id=[int]$record.Id;$path=Join-Path $paths.State "replacement-$id.json"
            try{
                if(-not [IO.File]::Exists($path)){$State.ReplacementCache.Remove($id);continue}
                $file=Get-Item -LiteralPath $path;$stamp="$($file.LastWriteTimeUtc.Ticks)|$($file.Length)"
                if($State.ReplacementCache.ContainsKey($id) -and $State.ReplacementCache[$id].Stamp -ceq $stamp){continue}
                $journal=ConvertFrom-Json ([IO.File]::ReadAllText($path))
                $oldId=0;$newId=0
                if($journal.Kind -cne 'InstanceReplacement' -or -not [int]::TryParse([string]$journal.OldId,[ref]$oldId) -or -not [int]::TryParse([string]$journal.NewId,[ref]$newId) -or $oldId -ne $id -or $newId -le $id){continue}
                $State.ReplacementCache[$id]=@{Stamp=$stamp;Journal=$journal}
            }catch{} 
        }
    }
    foreach($record in @($Records|Sort-Object {[int]$_.Id})){
        $cached=$State.ReplacementCache[[int]$record.Id]
        if(-not $cached -or -not (Test-InstanceReplacementPending $cached.Journal)){continue}
        $journal=$cached.Journal
        $successor=Get-InstanceReplacementSuccessor $Settings $journal $State.ReplacementHistory $State.ReplacementSuccessors
        $step=if($journal.Step){[string]$journal.Step}else{[string]$journal.Phase}
        @{FromId=[int]$journal.OldId;ToId=[int]$journal.NewId;Chain=$successor.Chain;Step=$step;Retrying=[bool]$journal.LastError;Reason=[string]$journal.LastError;Queued=($record.BusyRole -ne 'Setup')}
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
    $snapshot=$Record.LiveStatus
    if($snapshot.InstanceId -ne $Record.Id){$snapshot=$null}
    $boot=[string]$snapshot.EmulatorState;$apps=@($snapshot.Apps)
    $summary=switch($boot){
        'VpnReady'{'VPN ready'};'Offline'{'Offline'};'Unresponsive'{'Unresponsive'};'Starting'{'Starting'};'Restarting'{'Restarting'};'Replacing'{'Replacing instance'};'DataReplacing'{'Replacing data'};'CloseRequested'{'Emulator close requested'};'Unknown'{'Status unavailable'};'DataMaintenance'{'App-data maintenance (root on)'};'RootOffReady'{'App data ready; root off'}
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
    elseif($Record.BusyRole -eq 'Setup'){$summary=if($summary -eq 'Checking'){'Setting up'}elseif($summary -in @('Starting','Restarting','Replacing','Replacing instance','Replacing data')){$summary}else{$summary+' (setup)'}}
    return @{Id=[int]$Record.Id;Status=[string]$summary}
}

function Publish-EmulatorWorkerStatus {
    param($Workers,$State,[switch]$Stopped,$Settings=$Config,$Records=@())
    if(-not $State.Path){return}
    if(-not $Stopped -and $State.NextPublish -gt [datetime]::UtcNow){return}
    $State.NextPublish=[datetime]::UtcNow.AddMilliseconds(200)
    $models=@(foreach($worker in $Workers){
        $id=if(-not $Stopped -and $worker.Task -and $worker.Record){[int]$worker.Record.Id}else{$null}
        @{Role=[string]$worker.Role;Number=[int]$worker.Number;InstanceId=$id;Retiring=[bool]$worker.Retiring}
    })
    $replacements=@()
    try{if(-not $Stopped){$replacements=@(Get-EmulatorReplacementStatus $Settings $Records $State)}}
    catch{} 
    $emulators=@()
    try{$emulators=@(foreach($record in @($Records|Where-Object{$_.Status -ne 'Retired'}|Sort-Object {[int]$_.Id})){Get-EmulatorLiveStatusModel $record -Stopped:$Stopped})}
    catch{} 
    $document=@{Version=1;Workers=$models;Replacements=$replacements;Emulators=$emulators;Endpoint=(Get-LauncherEndpointSnapshot)}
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
    $lastMonitorId=-1
    $thresholdWaitId=-1
    try{
        $workers.Add((New-EmulatorPoolRunspace $FunctionDefinitions 'Monitor' 0))
        Sync-EmulatorPoolCapacity $workers $desiredCapacity $FunctionDefinitions
        Write-Host "Monitoring $($records.Count) emulators. Setup workers follow the loading limit."
        while($true){
            foreach($worker in $workers){Write-EmulatorPoolTurnMessages $worker;$null=Complete-EmulatorPoolTurn $worker $Settings}
            foreach($record in @($records|Where-Object{$_.Status -eq 'Retired' -and -not $_.BusyRole})){
                $id=[int]$record.Id;$null=$records.Remove($record)
                $Settings.LdPlayerIds=@($Settings.LdPlayerIds|Where-Object{$_ -ne $id})
                $Settings.ExcludedLdPlayerIds=@(@($Settings.ExcludedLdPlayerIds)+@($id)|Sort-Object -Unique)
                $scheduler.Active.Remove($id);$scheduler.InitialPending=@($scheduler.InitialPending|Where-Object{$_ -ne $id})
                Write-Host "Removed obsolete LDPlayer $id from the worker pool after its replacement chain was finalized."
            }
            if(Test-FlowStopRequested){
                $activeRestoreIds=@()
                try{$activeRestoreIds=@(Get-ActiveRestoreInstanceIds)}catch{Write-Host 'Waiting to verify active instance replacements before stopping...';Start-Sleep -Milliseconds 500;continue}
                foreach($worker in $workers){
                    if($worker.Task -and $worker.Record.Id -notin $activeRestoreIds -and -not $worker.Handle.IsCompleted){
                        $worker.StopReason='Tool stopped';try{$worker.Task.Stop()}catch{}
                    }
                }
                if(@($workers|Where-Object{$_.Task -and -not $_.Handle.IsCompleted}).Count -eq 0){break}
                Start-Sleep -Milliseconds 200;continue
            }
            try{
                Update-InstanceReplacementHandoffs -Settings $Settings -Jobs @($records|ForEach-Object{$_.Proxy}) -Scheduler $scheduler
                Sync-EmulatorPoolReplacementRecords $Settings $records.ToArray()
            }catch [System.Management.Automation.PipelineStoppedException]{throw}
            catch [OperationCanceledException]{throw}
            catch{Write-Host ('Replacement worker handoff will retry: '+$_.Exception.Message)}
            try{Update-EmulatorWindowLayout -Settings $Settings -State $layoutState}catch{Write-Host ('Automatic arrangement did not finish. Use Arrange windows to retry. '+$_.Exception.Message)}
            Sync-EmulatorPoolReplacementPriority $records $scheduler
            try{Update-BootScheduler -Scheduler $scheduler -AliveIds @($records|ForEach-Object{[int]$_.Id})}
            catch [System.Management.Automation.PipelineStoppedException]{throw}
            catch [OperationCanceledException]{throw}
            catch{Write-Host ('Emulator setup queue will retry: '+$_.Exception.Message)}
            
            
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
            if(-not $monitor.Task -and (Test-EmulatorPoolWorkDue $monitor)){
                $eligible=@(Get-EmulatorPoolMonitorCandidates $records)
                $candidate=Select-EmulatorPoolMonitorCandidate $eligible $lastMonitorId
                if(-not $candidate){$candidate=$eligible|Select-Object -First 1}
                if($candidate){$lastMonitorId=[int]$candidate.Id;Start-EmulatorPoolTurn $monitor $candidate $Settings}
            }
            Publish-EmulatorWorkerStatus -Workers $workers -State $workerStatus -Settings $Settings -Records $records.ToArray()
            Wait-EmulatorPoolWork $workers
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
    [LauncherLogView]::Append($Ui.Log,$Text)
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
    if($Config.PostSyncDelay -gt 0){Write-FlowStatus "Closing emulator in $($Config.PostSyncDelay)s...";Wait-FlowPause $Config.PostSyncDelay}
}

function Get-LauncherShutdownWorkerFunctionNames {return @('Assert-PoolSetupTurn','Clear-ProcessCheckCache','Close-AppsBeforeManualShutdown','Confirm-AdbTransportFailure','ConvertTo-NativeArgument','Enter-EmulatorLoadingSlot','Enter-LauncherAdbInterval','Format-LauncherLogReason','Get-AdbTransportFailure','Get-AppAttemptFailureKey','Get-InstanceInfo','Get-LoadingLimitPolicy','Get-NoRootConfigPath','Get-NoRootRootMode','Get-UniversalAdbInterval','Initialize-LauncherAdbInterval','Invoke-Android','Invoke-LauncherCloseInstance','Invoke-Ld','Invoke-NoRootNative','New-LdCommandTimeoutError','Prepare-GameAppDataForOpening','Register-AppAttemptFailure','Register-FlowStageTimeout','Register-GameAttemptFailure','Request-EmulatorLoadingSlot','Request-NoRootReplacement','Reset-AppCrashTracking','Set-BootRequestPhase','Set-EmulatorLiveObservation','Set-EmulatorRestoreRequired','Start-LauncherProcess','Sync-AppCrashBoot','Test-EmulatorResponsive','Test-FlowStopRequested','Test-LoadingActionPermission','Test-StatusCheckCommand','Wait-FlowPause','Wait-LoadingActionPermission','Wait-StatusCheckSlot','Write-FlowStatus')}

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
        $values=Read-LauncherUiConfig $configPath;$delay=10
        if($values.PostSyncDelay -and (-not [int]::TryParse([string]$values.PostSyncDelay,[ref]$delay) -or $delay -lt 0 -or $delay -gt 3600)){throw 'Pause after disk sync must be between 0 and 3600 seconds.'}
        $Config.PostSyncDelay=$delay;$Config.LauncherRelaunchDelay=0;$Config.CommandTimeout=10;$Config.StopFilePath=$StopFile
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

    Stop-LauncherUiRandomText
    if($Ui.SdTask){throw 'Wait for SD replacement to finish or cancel it first.'}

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
    if($Ui.SdTask){throw 'Wait for SD replacement to finish or cancel it first.'}

    if($Ui.ExportTask -or $Ui.ImportTask){throw 'Wait for app-data export/import to finish or cancel it first.'}
    if($Ui.ForceClosePending -or $Ui.ForceCloseTask){return}
    $message="Force close ALL running dnplayer.exe, ld9boxheadless.exe, ld9BoxSVC.exe and adb.exe processes?`r`n`r`nThis affects every LDPlayer instance, including excluded instances. Unsaved app progress may be lost.`r`n`r`nThe tool will stop its workers and finish any active disk operation before force closing these processes."
    $answer=[Windows.Forms.MessageBox]::Show($Ui.Form,$message,'Force close LDPlayer',[Windows.Forms.MessageBoxButtons]::YesNo,[Windows.Forms.MessageBoxIcon]::Warning,[Windows.Forms.MessageBoxDefaultButton]::Button2)
    if($answer -ne [Windows.Forms.DialogResult]::Yes){return}

    Stop-LauncherUiRandomText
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
        if(($Ui.Process -and -not $Ui.Process.HasExited) -or (Test-LauncherRunning $Ui.Directory) -or $Ui.ArrangeTask -or $Ui.RandomTextTask){return}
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
    if($Ui.SdTask){throw 'Wait for SD replacement to finish or cancel it first.'}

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
    $names=@('Get-LauncherBatchNativeListing','Get-LauncherWindowListing','Invoke-LauncherWindowArrangement','Get-LauncherRunPaths','ConvertTo-NativeArgument','Test-StatusCheckCommand','Wait-StatusCheckSlot','Start-LauncherProcess','Invoke-Ld','New-LdCommandTimeoutError','Clear-ProcessCheckCache','Initialize-EmulatorWindowLayoutNative','Get-EmulatorWindowInventory','Get-EmulatorHostWindowGeometry','Get-EmulatorWindowWorkArea','Get-EmulatorWindowLayoutPlan','Get-LauncherGroupWindowLayoutPlan','Test-LauncherServerGroupId','Read-InstanceReplacementHistory','Get-InstanceReplacementOrigin','Get-InstanceReplacementPaths','Get-LauncherConfigRoot','Set-EmulatorHostWindowPlacement','Update-EmulatorWindowLayout')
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
    if($Ui.InstancesPerRow){$columns=10;if(-not [int]::TryParse([string]$values.InstancesPerRow,[ref]$columns) -or $columns -lt 1 -or $columns -gt 50){throw 'Instances per row must be a whole number from 1 to 50.'};$Ui.InstancesPerRow.Value=$columns}
    Update-LauncherPiaGroupChoices -ReloadSelection
    Restore-LauncherLaunchChoices
    if(-not $values.Contains('UniversalAdbInterval')){$values['UniversalAdbInterval']='2'}
    if(-not $values.Contains('RobloxEndpointProxy')){$values['RobloxEndpointProxy']=''}
    if(-not $values.Contains('AppAttemptFailureLimit')){$values['AppAttemptFailureLimit']='2'}
    if(-not $values.Contains('AppStateRecoveryTimeout')){$values['AppStateRecoveryTimeout']='10'}
    if(-not $values.Contains('ResetInstanceCount')){$values['ResetInstanceCount']='20'}
    if(-not $values.Contains('InstancesPerRow')){$values['InstancesPerRow']='10'}
    foreach($key in @('PackageCheckFailuresBeforeRestart','PackageCheckRecoveryCyclesBeforeRestore','AppCrashLimit')){if(-not $values.Contains($key)){$values[$key]='2'}}
    if(-not $values.Contains('MaxReplacingInstances')){$values['MaxReplacingInstances']='1'}
    if(-not $values.Contains('LoadingInstanceThreshold')){$values['LoadingInstanceThreshold']='10'}
    if(-not $values.Contains('MaxLoadingInstancesAboveThreshold')){$values['MaxLoadingInstancesAboveThreshold']='3'}
    if(-not $values.Contains('PackageCheckRetryDelay')){$values['PackageCheckRetryDelay']='10'}

    if(-not $values.Contains('RecoveryMode')){$values['RecoveryMode']='Backup'}
    if(-not $values.Contains('RecoveryTemplateId')){$values['RecoveryTemplateId']='0'}
    $labels=@{PiaProtectedTimeout='Wait for PIA green top bar (seconds)';VpnPollInterval='VPN check interval (seconds)';VpnFailuresBeforeDataReplacement='Consecutive VPN failures before data replacement';UniversalAdbInterval='Universal ADB interval (seconds)';RobloxEndpointProxy='Roblox endpoint proxy (login:password@host:port)';AppStateRecoveryTimeout='Unknown/hidden/closed app timeout (seconds)';AppAttemptFailureLimit='Failed app/game attempts before data replacement';GamePackages='Game app packages';MaxLoadingInstances='Emulators loading at once';MaxReplacingInstances='Concurrent recoveries (data/instance)';InstanceOpenTimeoutLimit='Startup timeouts before data replacement';GameOpenTimeoutLimit='Game timeouts before data replacement';RestoreBackupFile='Restore backup (.ldbk)';AutoRestartHours='Restart after (hours)';PostSyncDelay='Pause after disk sync (seconds)';ExcludedLdPlayerIds='Excluded emulator IDs';LdPlayerInstallPath='LDPlayer installation folder';GameCheckInterval='Game check interval (seconds)';GameHomeTimeout='Home timeout after link (seconds)';GameJoinTimeout='Join timeout (seconds)';LauncherOpenTimeout='Game app opening timeout (seconds)'}
    $Ui.Settings.Rows.Clear()
    $labels['InstancesPerRow']='Instances per row'
    $labels['ResetInstanceCount']='Game emulators after reset (plus template 0)'
    $labels['InstanceOpenTimeoutLimit']='Startup attempts before disk recovery'
    $labels['PackageCheckRetryDelay']='Pause between package checks (seconds)'

    $labels['RestoreBackupFile']='Reset backup (.ldbk)'
    $labels['PackageCheckFailuresBeforeRestart']='Failed package checks before creating a replacement instance'
    $labels['PackageCheckRecoveryCyclesBeforeRestore']='Failed package-check loads before disk recovery'
    $labels['AppCrashLimit']='Crashes of the same app before data replacement'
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
        MaxReplacingInstances='Recoveries at once (data and instance)'
        EmulatorsPerServerLink='Emulators per server link / group'
        InstanceOpenTimeoutLimit='Startup timeouts before data replacement'
        VpnFailuresBeforeDataReplacement='Consecutive VPN failures before data replacement'
        AppCrashLimit='Crashes of the same app before data replacement'
        AppAttemptFailureLimit='Failed app opens or joins before data replacement'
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
        PostSyncDelay='Wait after disk sync before closing (seconds)'
        MonitorGame='Regular game checks (1 on, 0 off)'
    }
    foreach($key in $simpleLabels.Keys){$labels[$key]=$simpleLabels[$key]}
    $groups=[ordered]@{
        'Instances and workload'=@('LdPlayerInstallPath','LdConsolePath','GamePackages','MaxLoadingInstances','LoadingInstanceThreshold','MaxLoadingInstancesAboveThreshold','MaxReplacingInstances','EmulatorsPerServerLink','InstancesPerRow')
        'Timeout and failure counts'=@('VpnFailuresBeforeDataReplacement','InstanceOpenTimeoutLimit','PackageCheckFailuresBeforeRestart','AppCrashLimit','AppAttemptFailureLimit','MaxServerLinkAttempts')
        'Timeouts (seconds)'=@('PiaProtectedTimeout','LdPlayerOpenTimeout','LauncherOpenTimeout','GameJoinTimeout','GameHomeTimeout','AppStateRecoveryTimeout','CommandTimeout')
        'Check intervals and retry delays (seconds)'=@('VpnPollInterval','UniversalAdbInterval','GameCheckInterval','PollInterval','MinCheckDelay','RetryDelay','PackageCheckRetryDelay','InstanceLaunchDelay','InstanceRelaunchDelay','LauncherRelaunchDelay')
        'Scheduled restart and shutdown'=@('AutoRestartHours','PostSyncDelay')
        'Game monitoring'=@('RobloxEndpointProxy','MonitorGame','GameReadyLogMarker','LogSnapshotLdPlayerId')
    }
    $hidden=@('InstancesPerRow','LaunchMode','SelectedEmulatorGroup','PiaServerGroup','EnableVpnCheck','GroupServerLink','PollInterval','MinCheckDelay','RobloxEndpointProxy','LogSnapshotLdPlayerId','GameReadyLogMarker','PackageCheckFailuresBeforeRestart','PackageCheckRetryDelay','ResetInstanceCount','RestoreBackupFile','RecoveryMode','RecoveryTemplateId','SkipRepairNextStart','ServerLink','GameOpenTimeoutLimit','PackageCheckRecoveryCyclesBeforeRestore','MaxInstanceLaunchAttempts')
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
    if($Ui.SdTask){throw 'Wait for SD replacement to finish or cancel it first.'}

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

    if($Ui.PiaGroup -and $Ui.PiaGroup.SelectedItem -and -not $Ui.PiaGroupsUnavailable){$values.PiaServerGroup=[string]$Ui.PiaGroup.SelectedItem.Country}
    if($Ui.ServerGroup){$values.SelectedEmulatorGroup=[string][math]::Max(0,$Ui.ServerGroup.SelectedIndex)}
    if($Ui.LaunchMode){$values.LaunchMode=if(Test-LauncherUiVpnOnly){'VpnOnly'}else{'GamesAndVpn'}}
    if($Ui.InstancesPerRow){$values.InstancesPerRow=[string][int]$Ui.InstancesPerRow.Value}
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
            $size=0L;foreach($property in $entry.Manifest.Files.PSObject.Properties){$size+=[long]$property.Value.Length}
            $models.Add([pscustomobject]@{Key=[string]$id;Values=[object[]]@($id,($entry.Manifest.Packages -join ', '),([math]::Round($size/1GB,2).ToString()+' GB'),$entry.Manifest.SavedUtc,'Verified backup','data.vmdk, sdcard.vmdk, config and VM registration')})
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
        Set-LauncherUiProperty $Ui.AppDataHint Text 'Complete emulator backups and account metadata are stored in the backup folder.'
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

function Wait-LauncherResetEmulatorsClosed {
    $null=Invoke-LauncherResetNative @('quitall') -TimeoutSeconds 30
    $deadline=[datetime]::UtcNow.AddSeconds(120);$stopped=0;$inventory=@{}
    while($stopped -lt 2){
        Assert-LauncherResetContinue
        $inventory=Get-LauncherResetInventory
        if(@($inventory.Values|Where-Object{$_.Running}).Count){$stopped=0}else{$stopped++}
        if([datetime]::UtcNow -ge $deadline){throw 'An emulator did not finish closing. No more reset files will be changed.'}
        if($stopped -lt 2){Start-Sleep -Seconds 1}
    }
    return $inventory
}

function Get-LauncherResetInstanceFiles {
    $install=$Config.LdPlayerInstallPath;$vms=Join-Path $install 'vms'
    Assert-InstanceReplacementDirectory $vms $install
    $items=New-Object 'System.Collections.Generic.List[string]'
    if([IO.Directory]::Exists($vms)){
        foreach($item in @(Get-ChildItem -LiteralPath $vms -Force)){
            if($item.PSIsContainer -and $item.Name -match '^leidian\d+$'){$items.Add($item.FullName)}
        }
        $configDirectory=Join-Path $vms 'config'
        Assert-InstanceReplacementDirectory $configDirectory $vms
        if([IO.Directory]::Exists($configDirectory)){
            foreach($item in @(Get-ChildItem -LiteralPath $configDirectory -Force -File)){
                if($item.Name -match '^leidian\d+[.]config(?:[.]bak)?$'){$items.Add($item.FullName)}
            }
        }
    }
    foreach($path in $items){
        Assert-InstanceReplacementDirectory $path $vms
        if($Config.RestoreBackupPath.StartsWith($path.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'The reset backup must be outside the emulator files being deleted.'}
        if([IO.Directory]::Exists($path)){
            
            foreach($child in @(Get-ChildItem -LiteralPath $path -Force -Recurse)){
                if($child.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Reset does not delete redirected emulator files.'}
            }
        }
    }
    return $items.ToArray()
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
        Assert-InstanceReplacementDirectory $StageDirectory $vms
        if($Id -lt 0 -or [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($StageDirectory)) -ine [IO.Path]::GetFullPath($vms) -or [IO.Path]::GetFileName($StageDirectory) -notmatch ('^[.]launcher-reset-'+$Id+'-[a-f0-9]{32}$')){throw 'Reset staging directory does not match its target ID.'}
        if(($Id -gt 0 -and $inventory.ContainsKey($Id) -and -not ($script:ResetNativeIds -and $script:ResetNativeIds[$Id])) -or (-not $RefreshTemplate -and ((Test-Path -LiteralPath $target) -or (Test-Path -LiteralPath $targetConfig)))){throw 'The reset target ID already exists. No instance was overwritten.'}
        $target=Join-Path $StageDirectory 'payload';$targetConfig=Join-Path $StageDirectory 'leidian.config'
    }elseif(-not $inventory.ContainsKey($Id)){throw "New emulator $Id was not registered at the expected ID."}
    foreach($path in @($target,$targetConfig)){Assert-InstanceReplacementDirectory $path $vms}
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
            $path=Join-Path $target $name;Assert-InstanceReplacementDirectory $path $vms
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
    foreach($path in @($target,$targetConfig,$stage)){Assert-InstanceReplacementDirectory $path $vms}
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
            Assert-InstanceReplacementDirectory $stage $vms
            foreach($child in @(Get-ChildItem -LiteralPath $stage -Force -Recurse)){if($child.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Reset staging cleanup does not follow redirected files.'}}
            [IO.Directory]::Delete($stage,$true)
        }
    }
}

function Publish-LauncherResetFiles {
    param([int]$Id,[string]$StageDirectory)
    $vms=Join-Path $Config.LdPlayerInstallPath 'vms';$target=Join-Path $vms "leidian$Id"
    $payload=Join-Path $StageDirectory 'payload';$targetConfig=Join-Path $vms "config\leidian$Id.config"
    foreach($path in @($target,$payload,$targetConfig,$StageDirectory)){Assert-InstanceReplacementDirectory $path $vms}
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
        Assert-InstanceReplacementDirectory $from $vms
        Assert-InstanceReplacementDirectory $to $vms
        if([IO.File]::Exists($to)){[IO.File]::Replace($from,$to,[NullString]::Value)}else{[IO.File]::Move($from,$to)}
    }
    $from=Join-Path $StageDirectory 'leidian.config'
    if([IO.File]::Exists($targetConfig)){[IO.File]::Replace($from,$targetConfig,[NullString]::Value)}else{[IO.File]::Move($from,$targetConfig)}
}

function Clear-LauncherResetState {
    $piaClaims=Get-LauncherPiaLocationClaimPath $Config;if([IO.File]::Exists($piaClaims)){[IO.File]::Delete($piaClaims)}
    $piaCache=Get-LauncherPiaCachePath $Config;if([IO.File]::Exists($piaCache)){[IO.File]::Delete($piaCache)}
    Clear-LegacyDiskBackupState
    $directory=(Get-LauncherConfigRoot $Config.ConfigFilePath)
    $appData=[IO.Path]::GetFullPath((Get-GameAppDataRoot $Config))
    if($appData -ine (Join-Path $directory 'backup')){throw 'Reset app-data cleanup target is outside the tool folder.'}
    Assert-InstanceReplacementDirectory $appData $directory
    if([IO.Directory]::Exists($appData)){
        $pendingDirectories=New-Object 'System.Collections.Generic.Stack[string]';$pendingDirectories.Push($appData)
        while($pendingDirectories.Count){
            $next=$pendingDirectories.Pop()
            foreach($child in @(Get-ChildItem -LiteralPath $next -Force)){
                Assert-InstanceReplacementDirectory $child.FullName $appData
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
        Assert-InstanceReplacementDirectory $item.FullName $vms
        foreach($child in @(Get-ChildItem -LiteralPath $item.FullName -Force -Recurse)){if($child.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Reset staging cleanup does not follow redirected files.'}}
        [IO.Directory]::Delete($item.FullName,$true)
    }
    $history=Get-InstanceReplacementPaths $Config
    if([IO.File]::Exists($history.History)){[IO.File]::Delete($history.History)}
    if([IO.Directory]::Exists($history.State)){
        foreach($file in @(Get-ChildItem -LiteralPath $history.State -File -Filter 'data-replacement-*.json')){if($file.Name -match '^data-replacement-\d+[.]json$'){[IO.File]::Delete($file.FullName)}}
        foreach($file in @(Get-ChildItem -LiteralPath $history.State -File -Filter 'replacement-*.json')){if($file.Name -match '^replacement-\d+[.]json$'){[IO.File]::Delete($file.FullName)}}
    }
    if([IO.Directory]::Exists($Config.RestoreStateDirectory)){
        foreach($file in @(Get-ChildItem -LiteralPath $Config.RestoreStateDirectory -File -Filter 'template-accounts-*.json')){if($file.Name -match '^template-accounts-\d+[.]json$'){[IO.File]::Delete($file.FullName)}}
        foreach($file in @(Get-ChildItem -LiteralPath $Config.RestoreStateDirectory -File -Filter 'restore-*.json')){
            if($file.Name -match '^restore-\d+-[a-f0-9]{32}[.]json$'){
                Assert-InstanceReplacementDirectory $file.FullName $Config.RestoreStateDirectory
                [IO.File]::Delete($file.FullName)
            }
        }
    }
    Clear-LauncherRecoveryQueues
}

function Initialize-LauncherResetTemplateRegistration {
    
    
    if(@(Get-LauncherResetInstanceFiles).Count){throw 'Old emulator files remain. Template creation was postponed.'}
    for($attempt=1;$attempt -le 4;$attempt++){
        Assert-LauncherResetContinue
        $inventory=Assert-LauncherResetClosed
        $remaining=@($inventory.Keys|Where-Object{[int]$_ -ne 0}|Sort-Object -Descending)
        if(-not $remaining.Count){break}
        Write-Host "Waiting for old emulator registrations to clear (IDs: $($remaining -join ','); attempt $attempt/4)..."
        if($attempt -eq 4){throw ('Old emulator registrations still remain: '+($remaining -join ',')+'. Reset has not added any new instances. Close LDMultiplayer and retry Reset emulators.')}
        foreach($id in $remaining){
            Assert-LauncherResetContinue;$null=Assert-LauncherResetClosed
            $null=Invoke-LauncherResetNative @('remove','--index',"$id")
        }
        Start-Sleep -Milliseconds 500
    }
    $inventory=Assert-LauncherResetClosed
    if($inventory.Count -eq 1 -and $inventory.ContainsKey(0)){
        Write-Host 'LDPlayer retained its closed default registration (ID 0). Reusing it for the template restore.'
    }elseif($inventory.Count -eq 0){
        $null=Invoke-LauncherResetNative @('add','--name','LDPlayer-0')
    }else{throw 'The template registration changed during reset. No backup was restored.'}
    $deadline=[datetime]::UtcNow.AddSeconds(10)
    do{
        Assert-LauncherResetContinue
        $inventory=Assert-LauncherResetClosed
        if($inventory.Count -eq 1 -and $inventory.ContainsKey(0)){return}
        if(@($inventory.Keys|Where-Object{[int]$_ -ne 0}).Count){throw ('Unexpected instance IDs appeared while creating template 0: '+(($inventory.Keys|Sort-Object) -join ',')+'. Reset stopped before restoring another ID.')}
        Start-Sleep -Milliseconds 500
    }while([datetime]::UtcNow -lt $deadline)
    throw 'Template 0 registration did not become available. Reset stopped before restoring a backup.'
}

function Remove-LauncherNativeResetInstance {
    param([int]$Id)
    Assert-LauncherResetContinue
    $inventory=Assert-LauncherResetClosed
    if(-not $inventory.ContainsKey($Id)){return}
    Write-Host "Deleting LDPlayer $Id using LDPlayer's built-in delete command..."
    $nativeFailure=$null
    try{$null=Invoke-LauncherResetNative @('remove','--index',"$Id")}
    catch{$nativeFailure=$_.Exception}
    $deadline=[datetime]::UtcNow.AddSeconds(30)
    do{
        Assert-LauncherResetContinue
        $inventory=Assert-LauncherResetClosed
        if(-not $inventory.ContainsKey($Id)){
            Write-Host "LDPlayer $Id was deleted by LDPlayer."
            return
        }
        
        
        if($Id -eq 0){
            Write-Host 'LDPlayer retained its closed default instance 0 after the built-in delete request. Its template files will be refreshed.'
            return
        }
        if($nativeFailure -or [datetime]::UtcNow -ge $deadline){
            if($nativeFailure){throw $nativeFailure}
            throw "LDPlayer did not delete instance $Id. Reset stopped before deleting remaining files or creating new instances."
        }
        Start-Sleep -Milliseconds 500
    }while($true)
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
    if($Ui.RandomTextTask){throw 'Wait for random typing to finish or cancel it first.'}

    if($Ui.SdTask){throw 'Wait for SD replacement to finish or cancel it first.'}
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
    $initial=20;if($null -ne $settings.ResetInstanceCount){$initial=[int]$settings.ResetInstanceCount}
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
        $configFile=Join-Path $vms "config\leidian$Id.config";Assert-InstanceReplacementDirectory $configFile $vms
        $configuration=ConvertFrom-Json ([IO.File]::ReadAllText($configFile))
        if(-not $configuration){throw "Native instance $Id has an incomplete configuration. Reset stopped before applying template files."}
        foreach($name in @('data.vmdk','sdcard.vmdk')){
            $disk=Join-Path $vms "leidian$Id\$name";Assert-InstanceReplacementDirectory $disk $vms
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
    if($Ui.RandomTextTask){throw 'Wait for random typing to finish or cancel it first.'}

    if($Ui.SdTask){throw 'Wait for SD replacement to finish or cancel it first.'}

    if($Ui.ExportTask -or $Ui.ImportTask){throw 'Wait for app-data export/import to finish or cancel it first.'}
    if($Ui.ForceClosePending -or $Ui.ForceCloseTask){throw 'Wait for force close to finish.'}
    if($Ui.Process -and -not $Ui.Process.HasExited){throw 'The previous run is still stopping. Wait until the status says Stopped.'}
    if(Test-LauncherRunning $Ui.Directory){throw 'The tool is already running from this folder.'}
    if($Ui.ArrangeTask){throw 'Wait for window arrangement to finish.'}
    if($Operation -eq 'Reset'){$settings=Get-LauncherResetSettings $Ui.ConfigPath}
    else{
        Assert-LauncherResetNotPending $Ui.Directory
        Save-LauncherUiSettings
        $settings=Read-FlowConfig -Path $Ui.ConfigPath
        $settings.LauncherVpnOnly=[bool](Test-LauncherUiVpnOnly)
        $group=if($Ui.ServerGroup){[math]::Max(0,$Ui.ServerGroup.SelectedIndex)}else{0}
        Assert-LauncherStartupConnections $settings $group
        if($Ui.PiaGroup -and $Ui.PiaGroup.SelectedItem -and $Ui.PiaGroup.SelectedItem.Country){$settings.PiaServerGroup=[string]$Ui.PiaGroup.SelectedItem.Country}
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
    if($path){[IO.File]::WriteAllText($path,'stop');$Ui.StopPending=$true;Add-LauncherUiLog "Stop requested. Waiting for workers and any active instance replacement to finish...`r`n"}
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
            $name=if($worker.Role -eq 'Monitor'){'Monitor'}else{'Setup '+[int]$worker.Number}
            $value=if($null -eq $worker.InstanceId){'idle'}else{'LDPlayer '+[int]$worker.InstanceId}
            if($worker.Retiring){$value+=' (stopping)'}
            $name+': '+$value
        })
        $text='Workers: '+($items -join '  |  ')
        $replacements=@(foreach($replacement in $status.Replacements){
            $state=if($replacement.Queued){'waiting for a loading slot'}elseif($replacement.Retrying){'retrying: '+$replacement.Step}else{$replacement.Step}
            if($replacement.Retrying -and -not $replacement.Queued -and $replacement.Reason){$reason=([string]$replacement.Reason -replace '[\r\n]+',' ');if($reason.Length -gt 120){$reason=$reason.Substring(0,117)+'...'};$state+='; '+$reason}
            $ids=if(@($replacement.Chain).Count -gt 2){$replacement.Chain -join " $([char]0x2192) "}else{"$($replacement.FromId) $([char]0x2192) $($replacement.ToId)"}
            "$ids ($state)"
        })
        if($replacements.Count){$text='Instance replacement: '+($replacements -join '  |  ')+"`r`n"+$text}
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
    Complete-LauncherUiRandomText

    Complete-LauncherUiWindowArrangement
    Complete-LauncherUiForceClose
    if($Ui.OutputSink){Add-LauncherUiLog ($Ui.OutputSink.Drain())}
    $ownRunning=$Ui.Process -and -not $Ui.Process.HasExited
    $busy=[bool]($ownRunning -or (-not $Ui.ExportTask -and -not $Ui.ImportTask -and -not $Ui.SdTask -and (Test-LauncherRunning $Ui.Directory)))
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
        if(-not $Ui.SdTask){$sdSettings=@{};foreach($key in $savedSettings.Keys){$sdSettings[$key]=$savedSettings[$key]};$sdSettings.ConfigFilePath=$Ui.ConfigPath;Assert-LauncherSdBackupsReady $sdSettings}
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
    if($Ui.SdTask){$canStart=$false}
    $canChooseGroup=$canStart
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
        Set-LauncherUiProperty $Ui.Progress Text $(if($Ui.VpnOnlyRun){'VPN only: connect PIA, then reopen closed emulators; root OFF.'}else{'Offline backups; Roblox endpoint and local readiness marker; root OFF.'}) 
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

    Update-LauncherUiSdReplacement
    Set-LauncherUiProperty $Ui.RandomText Enabled (-not ($Ui.ForceClosePending -or $Ui.ForceCloseTask -or $Ui.ExportTask -or $Ui.ImportTask -or $Ui.SdTask -or $resetBusy))
    if($Ui.RandomTextTask){foreach($name in @('Start','Reset','ExportData','ImportData','ReplaceSd')){Set-LauncherUiProperty $Ui[$name] Enabled $false}}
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
    $resetCount=New-Object Windows.Forms.NumericUpDown;$Ui.ResetCount=$resetCount;$resetCount.Minimum=0;$resetCount.Maximum=1000;$resetCount.Value=20;$resetCount.Visible=$false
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
    $linkPanel=New-Object Windows.Forms.TableLayoutPanel;$linkPanel.Dock='Top';$linkPanel.AutoSize=$true;$linkPanel.ColumnCount=1;$linkPanel.RowCount=7
    $null=$linkPanel.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new([Windows.Forms.SizeType]::Percent,100))
    $linkLabel=New-Object Windows.Forms.Label;$linkLabel.Text='Server links';$linkLabel.AutoSize=$true;$linkPanel.Controls.Add($linkLabel,0,0)
    $linksInput=New-Object Windows.Forms.TextBox;$Ui.ServerLinks=$linksInput;$linksInput.Multiline=$true;$linksInput.AcceptsReturn=$true;$linksInput.WordWrap=$true;$linksInput.ScrollBars='Vertical';$linksInput.Dock='Top';$linksInput.Height=48;$linksInput.MaxLength=1048576;$linkPanel.Controls.Add($linksInput,0,1)
    $linkCount=New-Object Windows.Forms.Label;$Ui.LinkCount=$linkCount;$linkCount.AutoSize=$true;$linkCount.Margin=[Windows.Forms.Padding]::new(3,3,3,10);$linkCount.ForeColor=[Drawing.Color]::FromArgb(153,169,190);$linkPanel.Controls.Add($linkCount,0,6)
    $proxyInput=New-Object Windows.Forms.TextBox;$Ui.EndpointProxy=$proxyInput;$proxyInput.Dock='Top';$proxyInput.MaxLength=8192;$proxyInput.Margin=[Windows.Forms.Padding]::new(3,5,3,0);$linkPanel.Controls.Add($proxyInput,0,2)
    $proxyLabel=New-Object Windows.Forms.Label;$proxyLabel.Text='Roblox endpoint proxy (optional): login:password@hostname:port';$proxyLabel.AutoSize=$true;$proxyLabel.Margin=[Windows.Forms.Padding]::new(3,3,3,5);$linkPanel.Controls.Add($proxyLabel,0,3)
    $groupLinkLabel=New-Object Windows.Forms.Label;$groupLinkLabel.Text='Server link for selected group';$groupLinkLabel.AutoSize=$true;$groupLinkLabel.Margin=[Windows.Forms.Padding]::new(3,8,3,3);$linkPanel.Controls.Add($groupLinkLabel,0,4)
    $groupLinkInput=New-Object Windows.Forms.TextBox;$Ui.GroupServerLink=$groupLinkInput;$groupLinkInput.Dock='Top';$groupLinkInput.MaxLength=8192;$groupLinkInput.Margin=[Windows.Forms.Padding]::new(3,3,3,8);$linkPanel.Controls.Add($groupLinkInput,0,5)

    $settingsLayout.Controls.Add($linkPanel,0,0);$settingsLayout.Controls.Add($grid,0,1)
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
    $replaceSd=New-Object LauncherDarkButton;$Ui.ReplaceSd=$replaceSd;$replaceSd.Text='Replace all SD cards';$replaceSd.Size=[Drawing.Size]::new(175,36);$replaceSd.Margin=[Windows.Forms.Padding]::new(0,4,8,4);$actions.Controls.Add($replaceSd)
    $replaceSd.Add_Click({try{Start-LauncherUiSdReplacement}catch{Add-LauncherUiLog ($_.Exception.Message+"`r`n");Show-LauncherAppDataNotice $_.Exception.Message 'SD replacement' -Failure}})
    Arrange-LauncherCompactToolbar
    $actions.Add_SizeChanged({if($Ui.Form.IsHandleCreated -and -not $Ui.Form.IsDisposed){$null=$Ui.Form.BeginInvoke([Action]{Update-LauncherUiToolbarHeight})}})
    $form.Add_Shown({Update-LauncherUiInputSizes;Update-LauncherUiToolbarHeight});$form.Add_Resize({Update-LauncherUiInputSizes;Update-LauncherUiToolbarHeight})
    $form.Add_FormClosing({
        param($sender,$event)
        if($Ui.SdTask){$event.Cancel=$true;[IO.File]::WriteAllText($Ui.SdTask.StopPath,'stop');return}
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
        Close-LauncherUiRandomText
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
    Initialize-GameAppDataStore
    if(@(Get-ActiveRestoreInstanceIds).Count -gt 0){Write-Host 'Waiting for an existing instance replacement to finish before starting repairs or emulators...'}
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
    try {Clear-LauncherRunState -Directory $runDirectory}
    catch {Write-Host ('Temporary state cleanup was skipped: '+$_.Exception.Message)}
    finally {
        if($runHeld -and $runPaths){
            try{$record=ConvertFrom-Json ([IO.File]::ReadAllText($runPaths.RecordPath));if($record.ProcessId -eq $PID){Remove-Item -LiteralPath $runPaths.RecordPath -Force -Confirm:$false -ErrorAction SilentlyContinue}}catch{}
        }
        if($runHeld){$runMutex.ReleaseMutex()};if($runMutex){$runMutex.Dispose()}
    }
}
