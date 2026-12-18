function Get-PanLog {
<#
.SYNOPSIS
Retrieve logs (traffic, threat, system, config, etc.) from a NGFW or Panorama
.DESCRIPTION
Retrieve logs from a NGFW or Panorama. Select the log with -Type and filter with -Filter using the same filter syntax as the
web interface Monitor tab. Newest logs are returned first, just like the web interface, unless -Oldest is specified.

PAN-OS log retrieval is asynchronous. A log query job is submitted, the job runs on the device, and logs are retrieved when the
job is finished. Get-PanLog does all of this, waits for the job, and returns the logs.
.NOTES
:: At-a-Glance ::
-Type defaults to traffic
-Count defaults to 100 logs. PAN-OS returns a maximum of 5000 logs per query. When -Count is greater than 5000, Get-PanLog
   submits as many queries as needed.
-Filter is the PAN-OS filter as you would type it in the web interface Monitor tab. Filtered remotely (API).
-After, -Before, and -Last are a convenience for filtering on time without having to write the PAN-OS filter by hand.

:: Log objects ::
Log fields differ for every log type and change between PAN-OS versions. Logs are returned as generic objects whose properties
are the native PAN-OS field names, exactly as returned by the XML-API (src, dst, sport, dport, app, action, rule, etc.).
Use Format-List * or Get-Member on a log to see what is available.

A few PascalCase properties are added by PowerPAN:
   TimeGenerated  [DateTimeOffset] of time_generated
   TimeReceived   [DateTimeOffset] of receive_time
   LogId          PAN-OS log ID
   Device         [PanDevice] the log was retrieved from

Each log has type names PanLog.<Type> (PanLog.Traffic, PanLog.Threat, etc.) and PanLog.

:: Web interface column names ::
Table output shows the same columns, in the same order, as the web interface Monitor tab does by default, with Device added.
Column headers are the property names so that what is displayed is what is typed in Select-Object, Where-Object, Sort-Object.
The property names come from PAN-OS and several differ from the web interface column labels.
   Web interface             Property               Note
   -------------             --------               ----
   Receive Time              TimeReceived           PowerPAN added, from receive_time
   Generated Time            TimeGenerated          PowerPAN added, from time_generated
   Type                      subtype                type is the log type itself: TRAFFIC, THREAT, SYSTEM
   From Zone                 from
   To Zone                   to
   Source                    src
   Source User               srcuser
   Destination               dst
   To Port                   dport
   Application               app
   Action                    action
   Rule                      rule
   Session End Reason        session_end_reason
   Bytes                     bytes
   Threat ID/Name            threatid               the name. Numeric ID is tid
   Severity                  severity
   File Name                 misc                   threat, wildfire, and data logs
   URL                       misc                   threat and url logs
   Category                  category
   URL Category List         url_category_list
   Verdict                   category               wildfire logs
   File Type                 filetype               wildfire logs
   Sender Address            sender                 wildfire logs
   Recipient Address         recipient              wildfire logs
   Source IPv4               src                    hipmatch logs
   Source IPv6               srcipv6                hipmatch logs
   Machine Name              machinename            hipmatch logs
   Operating System          os                     hipmatch logs
   HIP                       matchname              hipmatch logs
   HIP Type                  matchtype              hipmatch logs
   Portal/Gateway            portal                 globalprotect logs
   Status                    status                 globalprotect logs
   Stage                     stage                  globalprotect logs
   Source Region             srcregion              globalprotect logs
   Host Name                 machinename            globalprotect logs
   Public IPv4               public_ip              globalprotect logs
   Public IPv6               public_ipv6            globalprotect logs
   Host ID                   hostid                 globalprotect logs
   Auth Method               auth_method            globalprotect logs
   Error                     error                  globalprotect and decryption logs
   Virtual System            vsys
   IP-Address                ip                     iptag logs
   IP Subnet/Range           ip_subnet_range        iptag logs
   Tag                       tag_name               iptag logs
   Event                     event_id               iptag logs
   Timeout                   timeout                iptag logs
   Source Name               datasourcename         iptag logs
   Source Type               datasource_type        iptag logs
   IP                        ip                     userid logs
   User                      user                   userid logs
   Timeout                   timeout                userid logs
   Data Source               datasource             userid logs
   Source Name               datasourcename         userid logs
   Source Type               datasourcetype         userid logs
   Factor Completion Time    factorcompletiontime   userid logs
   Factor Number             factorno               userid logs
   User Provided by Source   userbysource           userid logs
   Policy Name               policy_name            decryption logs. The decryption rule, rule is the security rule
   Proxy Type                proxy_type             decryption logs
   Root Common Name          root_cn                decryption logs
   Root Status               root_status            decryption logs
   Subject Common Name       cn                     decryption logs
   Issuer Common Name        issuer_cn              decryption logs
   Certificate Start Date    notbefore              decryption logs
   Certificate End Date      notafter               decryption logs
   Server Name Indication    sni                    decryption logs
   TLS Version               tls_version            decryption logs
   Certificate Serial Number cert_serial            decryption logs
   Certificate Fingerprint   fingerprint            decryption logs
   Error Index               err_index              decryption logs
   Certificate Key Size      cert_size              decryption logs
   Tunnel ID                 tunnelid               tunnel logs
   Monitor Tag               monitortag             tunnel logs
   Session ID                sessionid
   Security Rule             rule                   tunnel logs
   Tunnel Inspection Rule    tunnel_insp_rule       tunnel logs
   Parent Session Id         parent_session_id      tunnel logs
   Destination User          dstuser
   Admin                     admin                  alarm logs
   Source Port               sport                  alarm logs
   Destination Port          dport                  alarm logs
   Rule Group                rulegroup              alarm logs
   Acknowledging Admin       ack_admin              alarm logs
   Time Acknowledged         time_acknowledged      alarm logs
   IP Address                ip                     auth logs
   Normalized User           normalize_user         auth logs
   Type                      clienttype             auth logs
   Proxy Auth Method         subtype                auth logs
   Rule                      authpolicy             auth logs. The authentication policy rule
   Event                     event                  auth logs
   Event                     eventid                system and globalprotect logs
   Object                    object                 system logs
   Description               opaque                 system and alarm logs
   Administrator             admin                  config logs
   Host                      host                   config logs
   Client                    client                 config logs
   Command                   cmd                    config logs
   Result                    result                 config logs
   Configuration Path        path                   config logs
   Full Path                 full-path              config logs
   Before Change             before-change-preview  config logs
   After Change              after-change-preview   config logs
   Sequence Number           seqno                  config logs
Property names containing a hyphen must be quoted when typed: $_.'full-path'   Select-Object 'full-path'
Table output is a selection. Every log has many more properties, see them with Format-List *

:: Empty fields ::
PAN-OS leaves a field out of a log entirely when the field is empty. Examples: a config log for a commit has no "path", a
traffic log has no "srcuser" when the source has no user mapping.

Get-PanLog evens this out. Logs returned together have the same properties, with the empty ones blank ($null).
"Together" is per device and per 5000 logs, which covers nearly every use.

What to be aware of:
   - A field that is empty on every log returned is not present on any of them. Format-List * or Get-Member on a handful of
     logs may not show every field the log type can have. Retrieve more logs, or a different -Filter, to see more fields.
   - Reading a field that is not present is fine. $_.srcuser is simply empty.
   - Export-Csv decides its columns from the first log only. When retrieving more than 5000 logs or from several devices, a
     field that does not appear until later is left out of the CSV. To be certain, name the columns before exporting:
        Get-PanLog ... | Select-Object TimeGenerated,admin,cmd,path,result | Export-Csv ...

:: Time ::
PAN-OS returns (and filters) log times in the device's local time without a time zone. Get-PanLog retrieves the device's time zone
   - to build TimeGenerated and TimeReceived as [DateTimeOffset], which are comparable across devices and to your own clock
   - to convert -After, -Before, and -Last to the device's local time before submitting the query
-After, -Before, and -Last filter on receive_time, same as the time range selector in the web interface.
When writing times directly in -Filter, use the device's local time: (receive_time geq '2025/03/24 18:00:00')

:: Panorama ::
Panorama returns logs it has collected from managed devices. To scope, filter in -Filter. Examples:
   (serial eq 0123456789) or (device_name eq 'fw01') or (vsys eq 'vsys2')

:: Paging ::
When more than 5000 logs are requested newest first and no -Before is specified, Get-PanLog adds an upper time bound of "now" to
the query. Without it, logs arriving while paging would shift the pages and cause duplicates.

:: Large Log -Count parameter ::
Beware of requesting large log counts. PAN-OS maximum is 5000. Counts beyond 5000 are doable, but with significant overhead
due to PAN-OS XML-API feature limits. Paging is implemented using XML-API skip parameter.
For example, Get-PanLog -Device $D -Count 12000 does the following:
   - Requests 5000 upper time bound *now* taking into account firewall time zone (receive_time leq '2026-12-17 12:07:24') gets Job ID 121
      - Polls for log job 121 to finish, processes result, and sends 5000 to pipeline
   - Requests 5000 skip 5000 upper time bound same previous *now* (receive_time leq '2026-12-17 12:07:24') gets Job ID 122
      - PAN-OS processes 10000 records, skips first 5000, returns 5000 to PowerPAN
      - Polls for log job 122 to finish, processes result, and sends next 5000 to pipeline
   - Requests 2000 skip 10000 upper time bound same previous *now* (receive_time leq '2026-12-17 12:07:24') gets Job ID 123
      - PAN-OS processes 12000 records, skips first 10000, returns 2000 to PowerPAN
      - Polls for log job 123 to finish, processes, result, and sends 2000 to pipeline

PAN-OS ends up processing 5000 + 10000 + 120000 (27000) to return 12000. Limits of PAN-OS XML-API.
Be mindful of requesting counts greater than 5000.
The *now* upper time bound used when > 5000 count to prevent logs arriving during paging from being captured multiple times.

:: Cleanup ::
If Get-PanLog is interrupted while waiting (Ctrl-C, or a downstream cmdlet like Select-Object -First), the device is asked to
stop the log query job. PAN-OS can keep the job around for a while afterwards, which is harmless.

:: Multiple devices ::
-Device accepts more than one PanDevice, as a parameter or from the pipeline. Devices are queried one after another.
-Count and -Skip apply to each device. -Count 100 against three devices returns up to 300 logs.
Logs are returned grouped by device in the order the devices were given. The Device property of each log is the PanDevice the
log was retrieved from. To interleave logs from several devices by time, pipe to Sort-Object TimeGenerated
If a device returns an error, the error is displayed and Get-PanLog continues with the next device.

:: Manual control of log query jobs ::
To submit a log query job and retrieve it later, or to stop one, use Invoke-PanXApi -Log. See help Invoke-PanXApi.
.INPUTS
PanDevice[]
   You can pipe a PanDevice to this cmdlet
.OUTPUTS
PSCustomObject (PanLog)
.EXAMPLE
Get-PanDevice "fw.lab.local" | Get-PanLog

The 100 most recent traffic logs.
.EXAMPLE
Get-PanDevice "fw.lab.local" | Get-PanLog -Type threat -Last "01:00:00"

Threat logs from the last hour (up to 100). -Last is a TimeSpan. "00:15:00" is 15 minutes, "1.00:00:00" is one day.
Could also use -Last (New-TimeSpan -Hours 1)
.EXAMPLE
$D = Get-PanDevice "fw.lab.local"
Get-PanLog -Device $D -Filter "(addr.src in 10.0.0.0/8) and (app eq ssl) and (action neq allow)" -Count 500

Traffic logs matching the filter. The filter is the same as would be typed in the web interface Monitor tab.
.EXAMPLE
$D = Get-PanDevice "fw.lab.local"
Get-PanLog -Device $D -Type system -After "2025-03-24 08:00" -Before "2025-03-24 17:00" -Oldest

System logs for a time range, oldest first. -After and -Before given without an offset are interpreted in the time zone of the
PowerShell session and converted to the device's time zone for you.
.EXAMPLE
Get-PanDevice "fw.lab.local" | Get-PanLog -Last "1.00:00:00" -Count 20000 |
   Group-Object -Property app | Sort-Object -Property Count -Descending | Select-Object -First 10 -Property Count,Name

Top 10 applications by log count across the last day (up to 20000 logs).
.EXAMPLE
Get-PanDevice "fw.lab.local" | Get-PanLog -Type url -Last "04:00:00" -Count 5000 |
   Where-Object { $_.action -like 'block*' } | Select-Object TimeGenerated,src,srcuser,category,misc

Further filter locally with Where-Object. Where possible, filter remotely with -Filter. It is much faster.
#>
   # PositionalBinding disabled. With a single parameter set PowerShell would otherwise make every parameter positional
   [CmdletBinding(PositionalBinding=$false)]
   param(
      [parameter(Mandatory=$true,ValueFromPipeline=$true,HelpMessage='PanDevice from which logs will be retrieved')]
      [PanDevice[]] $Device,
      [parameter(HelpMessage='Log type. Default is traffic')]
      [ValidateSet('traffic','threat','url','wildfire','data','hipmatch','globalprotect','iptag','userid','decryption','tunnel',
         'config','system','alarm','auth','corr','corr-detail','corr-categ','gtp','external')]
      [String] $Type = 'traffic',
      [parameter(HelpMessage='Log filter, same syntax as the web interface Monitor tab. Filtered remotely (API)')]
      [String] $Filter,
      [parameter(HelpMessage='Logs received at or after this time. Cannot be used with -Last')]
      [DateTimeOffset] $After,
      [parameter(HelpMessage='Logs received at or before this time. Cannot be used with -Last')]
      [DateTimeOffset] $Before,
      [parameter(HelpMessage='Logs received within the last TimeSpan. "01:00:00" is one hour. Cannot be used with -After or -Before')]
      [TimeSpan] $Last,
      [parameter(HelpMessage='Maximum number of logs to retrieve (per device). Default is 100')]
      [ValidateRange(1,[Int]::MaxValue)]
      [Int] $Count = 100,
      [parameter(HelpMessage='Number of logs to skip. Default is 0')]
      [ValidateRange(0,[Int]::MaxValue)]
      [Int] $Skip = 0,
      [parameter(HelpMessage='Return oldest logs first. Default is newest first')]
      [Switch] $Oldest,
      [parameter(HelpMessage='Maximum seconds to wait for each log query job to finish. Default is 300')]
      [ValidateRange(1,[Int]::MaxValue)]
      [Int] $TimeoutSec = 300
   )

   Begin {
      # Propagate -Verbose to this module function, https://tinyurl.com/y5dcbb34
      if($PSBoundParameters.Verbose) { $VerbosePreference = 'Continue' }
      # Announce
      Write-Verbose ('{0}:' -f $MyInvocation.MyCommand.Name)

      # PAN-OS maximum number of logs per log query job
      $NLogsMax = 5000
      # PAN-OS log time format used in filters, in device local time. Example: 2025/02/20 21:05:20
      $TimeFormat = 'yyyy/MM/dd HH:mm:ss'
      $Culture = [System.Globalization.CultureInfo]::InvariantCulture

      # Parameter combinations not enforceable with parameter sets without making a mess of them
      if($PSBoundParameters.ContainsKey('Last') -and ($PSBoundParameters.ContainsKey('After') -or $PSBoundParameters.ContainsKey('Before'))) {
         Write-Error ('{0}: -Last cannot be used with -After or -Before' -f $MyInvocation.MyCommand.Name) -ErrorAction Stop
      }
      if($PSBoundParameters.ContainsKey('Last') -and $Last -le [TimeSpan]::Zero) {
         Write-Error ('{0}: -Last must be a positive TimeSpan' -f $MyInvocation.MyCommand.Name) -ErrorAction Stop
      }
      if($PSBoundParameters.ContainsKey('After') -and $PSBoundParameters.ContainsKey('Before') -and $After -gt $Before) {
         Write-Error ('{0}: -After is later than -Before' -f $MyInvocation.MyCommand.Name) -ErrorAction Stop
      }

      # "Now" for -Last and for paging upper bound. Determined once so that every device gets the same window.
      $Now = [DateTimeOffset]::Now
      # API direction. Only sent when not the PAN-OS default (backward)
      $Dir = if($Oldest.IsPresent) { 'forward' } else { 'backward' }

      # Device TimeZoneInfo is needed for
      #  - Converting -After, -Before, -Last, and paging upper bound to device local time for the query
      #  - Building DateTimeOffset properties on the logs returned
      # Cache by device name to avoid retrieving more than once per device (same device piped more than once)
      $TimeZoneCache = @{}
   } # Begin Block

   Process {
      foreach($DeviceCur in $PSBoundParameters.Device) {
         Write-Verbose ('{0}: Device: {1} Type: {2}' -f $MyInvocation.MyCommand.Name,$DeviceCur.Name,$Type)

         # More than one log query job is needed and logs are newest first. See NOTES on paging
         $PageUpperBound = ($Count -gt $NLogsMax) -and (-not $Oldest.IsPresent) -and (-not $PSBoundParameters.ContainsKey('Before'))

         if(-not $TimeZoneCache.ContainsKey($DeviceCur.Name)) {
            $TimeZoneCache.Add($DeviceCur.Name, (GetPanTimeZone -Device $DeviceCur))
         }
         $TimeZoneInfo = $TimeZoneCache[$DeviceCur.Name]

         # Build the API query. User's -Filter, if any, is wrapped in parentheses and and'ed with time filters, if any
         $QueryPart = [System.Collections.Generic.List[String]]@()
         if($Filter) {
            $QueryPart.Add($Filter)
         }
         if($PSBoundParameters.ContainsKey('After')) {
            $QueryPart.Add("receive_time geq '{0}'" -f [TimeZoneInfo]::ConvertTime($After,$TimeZoneInfo).ToString($TimeFormat,$Culture))
         }
         if($PSBoundParameters.ContainsKey('Last')) {
            $QueryPart.Add("receive_time geq '{0}'" -f [TimeZoneInfo]::ConvertTime($Now.Subtract($Last),$TimeZoneInfo).ToString($TimeFormat,$Culture))
         }
         if($PSBoundParameters.ContainsKey('Before')) {
            $QueryPart.Add("receive_time leq '{0}'" -f [TimeZoneInfo]::ConvertTime($Before,$TimeZoneInfo).ToString($TimeFormat,$Culture))
         }
         elseif($PageUpperBound) {
            $QueryPart.Add("receive_time leq '{0}'" -f [TimeZoneInfo]::ConvertTime($Now,$TimeZoneInfo).ToString($TimeFormat,$Culture))
         }
         # A lone part (the user's -Filter or a single time filter) is sent as-is
         if($QueryPart.Count -gt 1) {
            $QueryCur = ($QueryPart | ForEach-Object { '({0})' -f $_ }) -join ' and '
         }
         else {
            $QueryCur = [String]$QueryPart[0]
         }

         # One log query job per page of up to PAN-OS maximum logs
         $Remaining = $Count
         $SkipCur = $Skip
         while($Remaining -gt 0) {
            $NLogs = [Math]::Min($Remaining,$NLogsMax)
            $InvokeParams = @{
               'Device' = $DeviceCur
               'Log' = $true
               'LogType' = $Type
               'NLogs' = $NLogs
               'Skip' = $SkipCur
            }
            if($QueryCur) { $InvokeParams.Add('Query',$QueryCur) }
            if($Dir -ne 'backward') { $InvokeParams.Add('Dir',$Dir) }
            # Same query on every page. Included each time to show exactly what is submitted
            Write-Verbose ('{0}: Device: {1} Submit NLogs: {2} Skip: {3} Dir: {4} Query: {5}' -f $MyInvocation.MyCommand.Name,$DeviceCur.Name,$NLogs,$SkipCur,$Dir,$QueryCur)

            $R = Invoke-PanXApi @InvokeParams
            $JobId = 0
            if($R.Status -ne 'success' -or -not [Int]::TryParse($R.Response.result.job,[ref]$JobId)) {
               Write-Error ('Device: {0} Submitting log query not successful Status: {1} Code: {2} Message: {3}' -f $DeviceCur.Name,$R.Status,$R.Code,$R.Message)
               # Nothing more to be done for this DeviceCur
               break
            }
            Write-Verbose ('{0}: Device: {1} JobId: {2}' -f $MyInvocation.MyCommand.Name,$DeviceCur.Name,$JobId)

            # Wait for the job to finish. On error or timeout nothing is returned (error already written)
            $R = WaitPanLogJob -Device $DeviceCur -JobId $JobId -TimeoutSec $TimeoutSec
            if(-not $R) {
               break
            }

            # Number of logs in this page. GetAttribute() as dot notation .count collides with PowerShell's own Count
            $PageCount = 0
            $XLogs = $R.Response.SelectSingleNode('result/log/logs')
            if($XLogs) { $null = [Int]::TryParse($XLogs.GetAttribute('count'),[ref]$PageCount) }
            Write-Verbose ('{0}: Device: {1} JobId: {2} Log count: {3}' -f $MyInvocation.MyCommand.Name,$DeviceCur.Name,$JobId,$PageCount)

            # Send logs to pipeline immediately (fast update for users, and no need to hold thousands of logs)
            NewPanLog -Response $R -Device $DeviceCur -Type $Type -TimeZoneInfo $TimeZoneInfo

            # A short page means there are no more logs matching the query
            if($PageCount -lt $NLogs) {
               break
            }
            $Remaining -= $PageCount
            $SkipCur += $PageCount
         } # while Remaining
      } # foreach Device
   } # Process block
   End {
   } # End block
} # Function
