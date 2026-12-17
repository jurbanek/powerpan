function NewPanLog {
<#
.SYNOPSIS
Creates and returns log object(s) from a PanResponse. Internal helper cmdlet.
.DESCRIPTION
Creates and returns log object(s) from the PanResponse of a finished log query job (type=log action=get).
.NOTES
:: Generic by design ::
Log fields differ for every log type (traffic has over 100) and change between PAN-OS versions.
Each log is built generically as a PSCustomObject from whatever fields the XML-API returns. There is no per log type mapping to maintain.
Property names are the native PAN-OS field names (src, dst, app, rule, time_generated), all lower case and snake_case.

:: Type names ::
Each log is given two type names to support Format/PanLog.Format.ps1xml views and for testing with -is / PSTypeNames
   PanLog.Traffic, PanLog.Threat, PanLog.System, etc. ("PanLog." followed by the log type with first character upper case)
   PanLog

:: PowerPAN added properties ::
Added properties are PascalCase to keep them visually distinct from the native PAN-OS fields.
   Device         [PanDevice] the log was retrieved from
   LogId          <entry logid="..."> attribute
   TimeGenerated  [DateTimeOffset] of native time_generated
   TimeReceived   [DateTimeOffset] of native receive_time
In the unlikely event a native PAN-OS field has the same name as an added property (PowerShell property names are not
case-sensitive), the native field is prefixed with an underscore.

:: Same properties for every log in a response ::
PAN-OS does NOT return the same fields for every log of a log type. Elements that would be empty are omitted from the <entry>.
Observed on PAN-OS:
   config log, cmd "edit"     <entry ...><cmd>edit</cmd><admin>a</admin>...<path> vsys  vsys1 address  H-1.1.1.1</path>...</entry>
   config log, cmd "commit"   <entry ...><cmd>commit</cmd><admin>a</admin>...</entry>      (no <path> element at all)
   traffic/url/threat logs    no <srcuser> element when there is no user mapping for the source

Building each log from only its own elements produces objects of the same type with different sets of properties. Reading a
missing property is harmless ($null), but anything taking its "shape" from the first object is not:
   Export-Csv / ConvertTo-Csv   columns come from the first object. Fields missing from the first log are dropped for all logs.
   Get-Member / Format-List *   on a single log, does not show fields that happen to be empty on that log.
   Set-StrictMode -Version 2+   reading a missing property is a terminating error.

To avoid this, the response is processed in two passes:
   1) Collect the union of field (element) names across every <entry> in the response, in first-seen order
   2) Build each log with every one of those properties, $null by default, then fill in what the <entry> has
Every log returned from a single call to NewPanLog has the same properties in the same order.

Known and accepted limits:
   - The guarantee is per response (one log query job, up to 5000 logs), not across calls. Get-PanLog calls NewPanLog once
     per job to keep streaming logs to the pipeline as they arrive. A union across all jobs would require holding every log in
     memory until the last job is finished.
   - A field that is empty on every log in the response is not present on any of them. PowerPAN has no knowledge of the fields a
     log type "should" have, by design (see Generic by design). A per log type list of fields would have to be maintained for
     every log type and PAN-OS version.
   - Property order follows first-seen order. A field missing from the first log lands where it was first seen in a later log,
     not at its native PAN-OS position.
   - A field repeated within a single <entry> (not observed) keeps the last value.

:: Times ::
PAN-OS returns time_generated and receive_time in the device's local time without a time zone or offset. "2025/03/24 18:00:13"
The device's TimeZoneInfo is used to determine the offset, including daylight saving time, in effect at each log's time.
See help for NewPanJob and GetPanTimeZone for more time zone related context.

Newer PAN-OS also returns high_res_timestamp, which includes milliseconds and an offset. "2026-12-08T11:59:08.279-06:00"
It is tempting to build TimeGenerated (or TimeReceived) from it. Do NOT.
PAN-OS documentation describes the three fields as
   time_generated       Time the log was generated on the dataplane
   receive_time         Time the log was received at the management plane
   high_res_timestamp   Time in milliseconds the log was received at the management plane
So it is a receive side time, not time_generated with more precision. It does not line up with receive_time either.
Observed on PAN-OS, it is consistently later than both by up to a couple of seconds:
   config log    time_generated 11:59:08   receive_time 11:59:07   high_res_timestamp 11:59:08.279
   traffic log   time_generated 11:50:28   receive_time 11:50:28   high_res_timestamp 11:50:29.332
   traffic log   time_generated 11:46:17                           high_res_timestamp 11:46:19.314
It is left as a native string field like any other. To use it: [DateTimeOffset]$Log.high_res_timestamp

:: Numbers ::
PAN-OS returns everything as a string. A short list of well-known counters are converted to Int64 so that sorting and measuring
behave as expected. Everything else remains a string. Converting everything that looks like a number is tempting, but breaks
values like serial numbers (leading zeros) and rules with numeric names.
.INPUTS
None
.OUTPUTS
PSCustomObject (PanLog)
.EXAMPLE
#>
   [CmdletBinding()]
   param(
      [parameter(Mandatory=$true,HelpMessage='PanResponse')]
      [PanResponse] $Response,
      [parameter(Mandatory=$true,HelpMessage='PanDevice')]
      [PanDevice] $Device,
      [parameter(Mandatory=$true,HelpMessage='Log type: traffic, threat, system, etc.')]
      [String] $Type,
      [parameter(Mandatory=$true,HelpMessage='TimeZoneInfo of PanDevice')]
      [TimeZoneInfo] $TimeZoneInfo
   )

   # Propagate -Verbose to this module function, https://tinyurl.com/y5dcbb34
   if($PSBoundParameters.Verbose) { $VerbosePreference = 'Continue' }
   # Announce
   Write-Verbose ('{0}:' -f $MyInvocation.MyCommand.Name)

   # PanLog.Traffic, PanLog.Threat, etc.
   $TypeName = 'PanLog.{0}{1}' -f $Type.Substring(0,1).ToUpper(),$Type.Substring(1).ToLower()

   # Native fields converted to Int64. See NOTES.
   $Int64Field = [System.Collections.Generic.HashSet[String]]::new([String[]]@(
      'bytes','bytes_sent','bytes_received','packets','pkts_sent','pkts_received','elapsed',
      'sport','dport','natsport','natdport','repeatcnt','sessionid'
   ))

   # PAN-OS log time format, in device local time. Example: 2025/02/20 21:05:20
   $TimeFormat = 'yyyy/MM/dd HH:mm:ss'
   $Culture = [System.Globalization.CultureInfo]::InvariantCulture
   $Style = [System.Globalization.DateTimeStyles]::None

   # SelectNodes() is used instead of PowerShell XML dot notation. It returns an empty list when there are no <entry> and
   # a list when there is a single <entry>. Dot notation returns $null and a lone XmlElement, respectively.
   $Entry = $PSBoundParameters.Response.Response.SelectNodes('result/log/logs/entry')

   # PowerPAN added properties, in display order. See NOTES.
   $AddedName = @('TimeGenerated','TimeReceived','LogId','Device')

   # First pass. PAN-OS omits empty fields, see NOTES on same properties for every log in a response.
   # Collect the union of native field names across all <entry>, in first-seen order, mapped to the property name to be used.
   # Not case-sensitive as PowerShell property names are not case-sensitive.
   $FieldProperty = [System.Collections.Specialized.OrderedDictionary]::new([System.StringComparer]::OrdinalIgnoreCase)
   foreach($EntryCur in $Entry) {
      foreach($NodeCur in $EntryCur.ChildNodes) {
         # Elements only, skip whitespace and comments
         if($NodeCur.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
         if(-not $FieldProperty.Contains($NodeCur.LocalName)) {
            # Native field with the same name as a PowerPAN added property is prefixed with an underscore. See NOTES.
            if($NodeCur.LocalName -in $AddedName) { $FieldProperty.Add($NodeCur.LocalName,'_' + $NodeCur.LocalName) }
            else { $FieldProperty.Add($NodeCur.LocalName,$NodeCur.LocalName) }
         }
      }
   }
   Write-Verbose ('{0}: Log count: {1} Field count: {2}' -f $MyInvocation.MyCommand.Name,$Entry.Count,$FieldProperty.Count)

   # Second pass. Build the logs.
   foreach($EntryCur in $Entry) {
      $Property = [ordered]@{
         'PSTypeName' = $TypeName
         'TimeGenerated' = $null
         'TimeReceived' = $null
         'LogId' = $EntryCur.GetAttribute('logid')
         'Device' = $PSBoundParameters.Device
      }
      # Every log gets every field found in the response, $null unless this <entry> has it
      foreach($PropertyNameCur in $FieldProperty.Values) {
         $Property[$PropertyNameCur] = $null
      }

      foreach($NodeCur in $EntryCur.ChildNodes) {
         # Elements only, skip whitespace and comments
         if($NodeCur.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
         $Name = $NodeCur.LocalName
         $Value = $NodeCur.InnerText

         # Times. Native string is kept as-is, DateTimeOffset version is added
         if($Name -ceq 'time_generated' -or $Name -ceq 'receive_time') {
            $DateTime = [DateTime]::MinValue
            if([DateTime]::TryParseExact($Value,$TimeFormat,$Culture,$Style,[ref]$DateTime)) {
               # GetUtcOffset() accounts for daylight saving time in effect at that DateTime
               $DateTimeOffset = [DateTimeOffset]::new($DateTime,$PSBoundParameters.TimeZoneInfo.GetUtcOffset($DateTime))
               if($Name -ceq 'time_generated') { $Property['TimeGenerated'] = $DateTimeOffset }
               else { $Property['TimeReceived'] = $DateTimeOffset }
            }
         }
         # Well-known counters
         elseif($Int64Field.Contains($Name)) {
            $Int64 = [Int64]0
            if([Int64]::TryParse($Value,[ref]$Int64)) { $Value = $Int64 }
         }

         $Property[$FieldProperty[$Name]] = $Value
      }

      # Casting to PSCustomObject with a PSTypeName key assigns the more specific type name. Add the general one after it.
      $LogNew = [PSCustomObject]$Property
      $LogNew.PSTypeNames.Insert(1,'PanLog')
      # Send to pipeline immediately. No aggregate, there can be thousands.
      $LogNew
   }
} # Function
