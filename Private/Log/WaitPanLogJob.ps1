function WaitPanLogJob {
<#
.SYNOPSIS
Waits for a log query job to finish and returns the PanResponse containing the logs. Internal helper cmdlet.
.DESCRIPTION
Polls a log query job (type=log action=get) until its status is FIN and returns the final PanResponse, which contains the logs.
Returns nothing, with a non-terminating error, if the job fails or does not finish within TimeoutSec.
.NOTES
:: Response while job is running ::
<response status="success"><result><job>...<status>ACT</status>...</job></result></response>

:: Response when job is finished ::
<response status="success"><result><job>...<status>FIN</status>...</job>
   <log><logs count="20" progress="100"><entry logid="...">...</entry>...</logs></log></result></response>

PAN-OS deletes the job automatically after the logs are retrieved successfully.

:: Cleanup ::
If the wait ends for any other reason (error, timeout, Ctrl-C, downstream cmdlet like Select-Object -First stopping the pipeline)
the job is stopped (type=log action=finish) from the finally block so it is not left running on the device.
.INPUTS
None
.OUTPUTS
PanResponse
.EXAMPLE
#>
   [CmdletBinding()]
   param(
      [parameter(Mandatory=$true,HelpMessage='PanDevice')]
      [PanDevice] $Device,
      [parameter(Mandatory=$true,HelpMessage='Log query job ID')]
      [Int] $JobId,
      [parameter(HelpMessage='Maximum seconds to wait for the job to finish')]
      [Int] $TimeoutSec = 300
   )

   # Propagate -Verbose to this module function, https://tinyurl.com/y5dcbb34
   if($PSBoundParameters.Verbose) { $VerbosePreference = 'Continue' }
   # Announce
   Write-Verbose ('{0}:' -f $MyInvocation.MyCommand.Name)

   $Activity = 'Log query job {0} on {1}' -f $JobId,$Device.Name
   # Poll interval starts short for quick queries and backs off for long ones
   $SleepMs = 250
   $SleepMsMax = 2000
   $Stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
   # Whether the job still needs to be stopped on the device when leaving
   $Cleanup = $true

   try {
      while($true) {
         $R = Invoke-PanXApi -Device $Device -Log -Get -JobId $JobId
         if($R.Status -ne 'success') {
            # Job is unknown to the device (never existed, expired, already retrieved). Nothing to stop.
            $Cleanup = $false
            Write-Error ('Device: {0} Log query job {1} not successful Status: {2} Code: {3} Message: {4}' -f $Device.Name,$JobId,$R.Status,$R.Code,$R.Message)
            return
         }

         $JobStatus = $R.Response.result.job.status
         # <logs> can be absent while the job is running
         $XLogs = $R.Response.SelectSingleNode('result/log/logs')
         # GetAttribute() is used instead of PowerShell XML dot notation. Dot notation .count collides with PowerShell's own Count
         $Progress = 0
         if($XLogs) { $null = [Int]::TryParse($XLogs.GetAttribute('progress'),[ref]$Progress) }
         Write-Verbose ('{0}: Device: {1} JobId: {2} Status: {3} Progress: {4}' -f $MyInvocation.MyCommand.Name,$Device.Name,$JobId,$JobStatus,$Progress)

         if($JobStatus -eq 'FIN') {
            # Logs retrieved. PAN-OS deletes the job on its own.
            $Cleanup = $false
            return $R
         }

         if($Stopwatch.Elapsed.TotalSeconds -ge $TimeoutSec) {
            Write-Error ('Device: {0} Log query job {1} did not finish within {2} seconds (Status: {3} Progress: {4}). Narrow the query or increase -TimeoutSec' -f
               $Device.Name,$JobId,$TimeoutSec,$JobStatus,$Progress)
            return
         }

         Write-Progress -Activity $Activity -Status ('Status: {0}' -f $JobStatus) -PercentComplete ([Math]::Min([Math]::Max($Progress,0),100))
         Start-Sleep -Milliseconds $SleepMs
         $SleepMs = [Math]::Min($SleepMs * 2,$SleepMsMax)
      }
   }
   finally {
      Write-Progress -Activity $Activity -Completed
      if($Cleanup) {
         # Best effort. Nothing can be sent to the pipeline from here when the pipeline is being stopped.
         try {
            $null = Invoke-PanXApi -Device $Device -Log -Finish -JobId $JobId
         }
         catch {
         }
      }
   }
} # Function
