function GetPanTimeZone {
<#
.SYNOPSIS
Returns a TimeZoneInfo object representing the time zone configured on a PanDevice. Internal helper cmdlet.
.DESCRIPTION
Returns a TimeZoneInfo object representing the time zone configured on a PanDevice. Internal helper cmdlet.
.NOTES
PAN-OS XML-API returns most times in the device's local time without a time zone or offset in the string. "2025/03/24 18:00:13"
The device's "tz database" time zone name (like "America/Chicago") is kept in deviceconfig/system/timezone.
See help for NewPanJob for more time zone related context.

If the time zone is not present in the configuration, the PAN-OS default of US/Pacific is assumed.
If the time zone cannot be retrieved or cannot be mapped to a TimeZoneInfo, a warning is displayed and UTC is returned.

To build a DateTimeOffset from a device local DateTime, use the returned TimeZoneInfo to determine the offset.
GetUtcOffset() accounts for daylight saving time in effect at that DateTime.
   $Offset = $TimeZoneInfo.GetUtcOffset($DateTime)
   [DateTimeOffset]::new($DateTime,$Offset)
.INPUTS
None
.OUTPUTS
TimeZoneInfo
.EXAMPLE
$TimeZoneInfo = GetPanTimeZone -Device $Device
#>
   [CmdletBinding()]
   param(
      [parameter(Mandatory=$true,Position=0,HelpMessage='PanDevice')]
      [PanDevice] $Device
   )

   # Propagate -Verbose to this module function, https://tinyurl.com/y5dcbb34
   if($PSBoundParameters.Verbose) { $VerbosePreference = 'Continue' }
   # Announce
   Write-Verbose ('{0}:' -f $MyInvocation.MyCommand.Name)

   $TimeZoneName = $null
   $XPath = "/config/devices/entry[@name='localhost.localdomain']/deviceconfig/system/timezone"
   $R = Invoke-PanXApi -Device $PSBoundParameters.Device -Config -Get -XPath $XPath
   if($R.Status -eq 'success') {
      $TimeZoneName = $R.Response.result.timezone
      # Time zone not present in configuration, PAN-OS is using its default
      if([String]::IsNullOrEmpty($TimeZoneName)) {
         Write-Verbose ('{0}: Device: {1} Time Zone not present in configuration, using PAN-OS default "US/Pacific"' -f $MyInvocation.MyCommand.Name,$PSBoundParameters.Device.Name)
         $TimeZoneName = 'US/Pacific'
      }
      else {
         Write-Verbose ('{0}: Device: {1} Time Zone: {2}' -f $MyInvocation.MyCommand.Name,$PSBoundParameters.Device.Name,$TimeZoneName)
      }
   }
   else {
      Write-Warning ('Device: {0} Unable to determine Device Time Zone, using "UTC". Status: {1} Code: {2} Message: {3}' -f
         $PSBoundParameters.Device.Name,$R.Status,$R.Code,$R.Message)
   }

   $TimeZoneInfo = $null
   if($TimeZoneName) {
      # Use the internal ConvertFromPanTimeZone helper to accommodate cross-platform nuances
      try {
         $TimeZoneInfo = ConvertFromPanTimeZone -Name $TimeZoneName
      }
      catch {
         Write-Warning ('Device: {0} Time Zone "{1}" not recognized by this system, using "UTC"' -f $PSBoundParameters.Device.Name,$TimeZoneName)
      }
   }
   # If it cannot be found, assume (likely incorrectly) UTC (it's a standard)
   if(-not $TimeZoneInfo) {
      $TimeZoneInfo = [TimeZoneInfo]::Utc
   }
   return $TimeZoneInfo
} # Function
