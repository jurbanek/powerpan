$ModuleName = 'PowerPAN'
$ModuleFilePath = Join-Path -Path $PSScriptRoot -ChildPath '../../PowerPAN.psd1'
Get-Module $ModuleName | Remove-Module -Force
Import-Module $ModuleFilePath -Force

Describe 'Get-PanLog Unit Tests' -Tag 'Unit' {
   InModuleScope $ModuleName {
      BeforeAll {
         # Builds a PanResponse as would be returned by Invoke-PanXApi, without a device
         function NewTestResponse {
            param([String] $Xml)
            $R = [PanResponse]::new()
            $XDoc = [System.Xml.XmlDocument]$Xml
            $R.Status = $XDoc.Item('response').GetAttribute('status')
            $R.Response = $XDoc.Item('response')
            return $R
         }
         # Builds the response of a finished log query job with the specified number of logs
         function NewTestLogResponse {
            param([Int] $Count, [Int] $LogIdStart = 0)
            $Sb = [System.Text.StringBuilder]::new()
            $null = $Sb.Append(('<response status="success"><result><job><status>FIN</status></job><log><logs count="{0}" progress="100">' -f $Count))
            for($i = 0; $i -lt $Count; $i++) {
               $null = $Sb.Append(('<entry logid="{0}"><receive_time>2025/07/01 12:00:01</receive_time><serial>001606000117</serial><type>TRAFFIC</type><time_generated>2025/01/01 12:00:00</time_generated><src>10.0.0.1</src><dport>443</dport><bytes>1234</bytes><rule>100</rule></entry>' -f ($LogIdStart + $i)))
            }
            $null = $Sb.Append('</logs></log></result></response>')
            return NewTestResponse -Xml $Sb.ToString()
         }

         $D = [PanDevice]::new()
         $D.Name = 'MyFirewall01'
         $Chicago = [TimeZoneInfo]::FindSystemTimeZoneById('America/Chicago')

         # MyFirewall02 is in a different time zone
         Mock GetPanTimeZone {
            if($Device.Name -eq 'MyFirewall02') { return [TimeZoneInfo]::FindSystemTimeZoneById('America/Los_Angeles') }
            return [TimeZoneInfo]::FindSystemTimeZoneById('America/Chicago')
         }
         Mock Start-Sleep {}
         Mock Write-Progress {}
      }

      BeforeEach {
         # State of the pretend device
         # Number of logs on the device matching any query
         $script:TestAvailable = 100000
         # When $true, log query jobs never finish
         $script:TestNeverFinish = $false
         # Name of a device on which submitting a log query fails
         $script:TestFailDevice = $null
         $script:TestSubmitted = [System.Collections.Generic.List[Hashtable]]@()
         $script:TestFinished = [System.Collections.Generic.List[Int]]@()
         $script:TestJob = @{}

         Mock Invoke-PanXApi {
            if($Log -and $LogType) {
               if($Device.Name -eq $script:TestFailDevice) {
                  return NewTestResponse -Xml '<response status="error" code="17"><msg><line>Invalid query</line></msg></response>'
               }
               $JobId = $script:TestSubmitted.Count + 1
               $script:TestSubmitted.Add(@{ Device = $Device.Name; LogType = $LogType; Query = $Query; NLogs = $NLogs; Skip = $Skip; Dir = $Dir })
               $script:TestJob[$JobId] = @{ NLogs = $NLogs; Skip = $Skip }
               return NewTestResponse -Xml ('<response status="success" code="19"><result><msg><line>query job enqueued with jobid {0}</line></msg><job>{0}</job></result></response>' -f $JobId)
            }
            elseif($Log -and $Get) {
               if($script:TestNeverFinish) {
                  return NewTestResponse -Xml '<response status="success"><result><job><status>ACT</status></job></result></response>'
               }
               $J = $script:TestJob[$JobId]
               $Count = [Math]::Max(0,[Math]::Min($J.NLogs,$script:TestAvailable - $J.Skip))
               return NewTestLogResponse -Count $Count -LogIdStart $J.Skip
            }
            elseif($Log -and $Finish) {
               $script:TestFinished.Add($JobId)
               return NewTestResponse -Xml '<response status="success"><result/></response>'
            }
         }
      }

      Context 'NewPanLog' {
         It 'Returns nothing when there are no logs' {
            $L = @(NewPanLog -Response (NewTestLogResponse -Count 0) -Device $D -Type traffic -TimeZoneInfo $Chicago)
            $L.Count | Should -Be 0
         }
         It 'Returns one log when there is a single log' {
            $L = @(NewPanLog -Response (NewTestLogResponse -Count 1) -Device $D -Type traffic -TimeZoneInfo $Chicago)
            $L.Count | Should -Be 1
         }
         It 'Assigns type names, native fields, and added properties' {
            $L = @(NewPanLog -Response (NewTestLogResponse -Count 3 -LogIdStart 40) -Device $D -Type traffic -TimeZoneInfo $Chicago)
            $L.Count | Should -Be 3
            $L[0].PSTypeNames[0] | Should -BeExactly 'PanLog.Traffic'
            $L[0].PSTypeNames[1] | Should -BeExactly 'PanLog'
            $L[2].LogId | Should -Be '42'
            $L[0].Device.Name | Should -Be 'MyFirewall01'
            $L[0].src | Should -Be '10.0.0.1'
            $L[0].time_generated | Should -Be '2025/01/01 12:00:00'
         }
         It 'Builds DateTimeOffset using the device time zone, with and without daylight saving time' {
            $L = @(NewPanLog -Response (NewTestLogResponse -Count 1) -Device $D -Type traffic -TimeZoneInfo $Chicago)
            # January, standard time
            $L[0].TimeGenerated | Should -BeOfType [DateTimeOffset]
            $L[0].TimeGenerated.Offset | Should -Be ([TimeSpan]::FromHours(-6))
            $L[0].TimeGenerated.UtcDateTime | Should -Be ([DateTime]::new(2025,1,1,18,0,0))
            # July, daylight saving time
            $L[0].TimeReceived.Offset | Should -Be ([TimeSpan]::FromHours(-5))
         }
         It 'Converts well-known counters only' {
            $L = @(NewPanLog -Response (NewTestLogResponse -Count 1) -Device $D -Type traffic -TimeZoneInfo $Chicago)
            $L[0].bytes | Should -BeOfType [Int64]
            $L[0].dport | Should -BeOfType [Int64]
            # Numeric rule name and serial with leading zeros remain strings
            $L[0].rule | Should -BeOfType [String]
            $L[0].serial | Should -BeExactly '001606000117'
         }
         Context 'Fields differing between logs' {
            BeforeAll {
               # PAN-OS omits empty fields. First has no path, second has path, third has neither path nor result but has srcuser
               $R = NewTestResponse -Xml ('<response status="success"><result><job><status>FIN</status></job><log><logs count="3" progress="100">' +
                  '<entry logid="1"><time_generated>2025/01/01 12:00:00</time_generated><cmd>commit</cmd><result>Submitted</result><bytes>10</bytes></entry>' +
                  '<entry logid="2"><time_generated>2025/01/01 12:00:01</time_generated><cmd>edit</cmd><path>vsys vsys1 address H-1.1.1.1</path><result>Succeeded</result></entry>' +
                  '<entry logid="3"><time_generated>2025/01/01 12:00:02</time_generated><cmd>delete</cmd><srcuser>acme\\bob</srcuser><device>native</device></entry>' +
                  '</logs></log></result></response>')
               $L = @(NewPanLog -Response $R -Device $D -Type config -TimeZoneInfo $Chicago)
            }
            It 'Gives every log the same properties in first-seen order' {
               $Expected = 'TimeGenerated,TimeReceived,LogId,Device,time_generated,cmd,result,bytes,path,srcuser,_device'
               $L.Count | Should -Be 3
               foreach($LogCur in $L) {
                  $LogCur.PSObject.Properties.Name -join ',' | Should -BeExactly $Expected
               }
            }
            It 'Leaves missing fields null and keeps present values and types' {
               $L[0].path | Should -BeNullOrEmpty
               $L[0].srcuser | Should -BeNullOrEmpty
               $L[0].bytes | Should -BeOfType [Int64]
               $L[1].path | Should -BeExactly 'vsys vsys1 address H-1.1.1.1'
               $L[1].bytes | Should -BeNullOrEmpty
               $L[2].result | Should -BeNullOrEmpty
               $L[2].cmd | Should -Be 'delete'
            }
            It 'Prefixes a native field named like an added property, on every log' {
               $L[2]._device | Should -Be 'native'
               $L[0].PSObject.Properties.Name | Should -Contain '_device'
               $L[2].Device.Name | Should -Be 'MyFirewall01'
            }
            It 'Produces CSV with a column for a field missing from the first log' {
               $Csv = @($L | ConvertTo-Csv)
               $Csv[0] | Should -Match '"path"'
               $Csv[2] | Should -Match 'vsys vsys1 address H-1.1.1.1'
            }
         }
         It 'Does not use high_res_timestamp for TimeGenerated' {
            # high_res_timestamp is not time_generated with more precision. On traffic logs it is seconds later. See NewPanLog NOTES
            $R = NewTestResponse -Xml '<response status="success"><result><log><logs count="1" progress="100"><entry logid="1"><time_generated>2025/01/01 12:00:17</time_generated><high_res_timestamp>2025-01-01T12:00:19.314-06:00</high_res_timestamp></entry></logs></log></result></response>'
            $L = @(NewPanLog -Response $R -Device $D -Type traffic -TimeZoneInfo $Chicago)
            $L[0].TimeGenerated | Should -Be ([DateTimeOffset]::new(2025,1,1,12,0,17,[TimeSpan]::FromHours(-6)))
            $L[0].high_res_timestamp | Should -BeExactly '2025-01-01T12:00:19.314-06:00'
         }
         It 'Uses the log type in the type name' {
            $L = @(NewPanLog -Response (NewTestLogResponse -Count 1) -Device $D -Type corr-detail -TimeZoneInfo $Chicago)
            $L[0].PSTypeNames[0] | Should -BeExactly 'PanLog.Corr-detail'
         }
      }

      Context 'Query' {
         It 'Defaults to traffic, 100 logs, no query, newest first' {
            $L = @(Get-PanLog -Device $D)
            $L.Count | Should -Be 100
            $script:TestSubmitted.Count | Should -Be 1
            $script:TestSubmitted[0].LogType | Should -Be 'traffic'
            $script:TestSubmitted[0].NLogs | Should -Be 100
            $script:TestSubmitted[0].Skip | Should -Be 0
            $script:TestSubmitted[0].Query | Should -BeNullOrEmpty
            $script:TestSubmitted[0].Dir | Should -BeNullOrEmpty
         }
         It 'Sends -Filter as-is when alone' {
            $null = Get-PanLog -Device $D -Type threat -Filter '(app eq ssl) or (app eq web-browsing)' -Count 10 -Skip 5 -Oldest
            $script:TestSubmitted[0].LogType | Should -Be 'threat'
            $script:TestSubmitted[0].Query | Should -BeExactly '(app eq ssl) or (app eq web-browsing)'
            $script:TestSubmitted[0].NLogs | Should -Be 10
            $script:TestSubmitted[0].Skip | Should -Be 5
            $script:TestSubmitted[0].Dir | Should -Be 'forward'
         }
         It 'Converts -After and -Before to device local time and combines with -Filter' {
            # 18:00 UTC is 12:00 in America/Chicago during standard time, 13:00 during daylight saving time
            $Start = [DateTimeOffset]::new(2025,1,1,18,0,0,[TimeSpan]::Zero)
            $End = [DateTimeOffset]::new(2025,7,1,18,0,0,[TimeSpan]::Zero)
            $null = Get-PanLog -Device $D -Filter 'app eq ssl' -After $Start -Before $End
            $script:TestSubmitted[0].Query | Should -BeExactly "(app eq ssl) and (receive_time geq '2025/01/01 12:00:00') and (receive_time leq '2025/07/01 13:00:00')"
         }
         It 'Converts -Last to a lower bound' {
            $null = Get-PanLog -Device $D -Last '01:00:00'
            $script:TestSubmitted[0].Query | Should -Match "^receive_time geq '\d{4}/\d\d/\d\d \d\d:\d\d:\d\d'$"
         }
         It 'Rejects -Last with -After' {
            { Get-PanLog -Device $D -Last '01:00:00' -After (Get-Date) } | Should -Throw
            $script:TestSubmitted.Count | Should -Be 0
         }
      }

      Context 'Paging' {
         It 'Submits one job per 5000 logs and pins an upper time bound' {
            $L = @(Get-PanLog -Device $D -Filter 'app eq ssl' -Count 12000)
            $L.Count | Should -Be 12000
            ($L.LogId | Select-Object -Unique).Count | Should -Be 12000
            $script:TestSubmitted.Count | Should -Be 3
            $script:TestSubmitted.NLogs | Should -Be @(5000,5000,2000)
            $script:TestSubmitted.Skip | Should -Be @(0,5000,10000)
            $script:TestSubmitted[0].Query | Should -Match "^\(app eq ssl\) and \(receive_time leq '.+'\)$"
            # Same upper bound on every page
            ($script:TestSubmitted.Query | Select-Object -Unique).Count | Should -Be 1
         }
         It 'Does not pin an upper time bound when oldest first' {
            $null = Get-PanLog -Device $D -Count 6000 -Oldest
            $script:TestSubmitted.Count | Should -Be 2
            $script:TestSubmitted[0].Query | Should -BeNullOrEmpty
         }
         It 'Stops when the device runs out of logs' {
            $script:TestAvailable = 7000
            $L = @(Get-PanLog -Device $D -Count 20000)
            $L.Count | Should -Be 7000
            $script:TestSubmitted.Count | Should -Be 2
         }
         It 'Honors -Skip when paging' {
            $null = Get-PanLog -Device $D -Count 6000 -Skip 300 -Oldest
            $script:TestSubmitted.Skip | Should -Be @(300,5300)
         }
      }

      Context 'Waiting' {
         It 'Stops the job on the device and writes an error when the job does not finish in time' {
            $script:TestNeverFinish = $true
            $L = @(Get-PanLog -Device $D -TimeoutSec 1 -ErrorVariable 'E' -ErrorAction SilentlyContinue)
            $L.Count | Should -Be 0
            $E.Count | Should -BeGreaterThan 0
            $script:TestFinished | Should -Be @(1)
         }
         It 'Stops the job on the device when interrupted while waiting' {
            $script:TestNeverFinish = $true
            # Stand-in for Ctrl-C or a stopped pipeline, both of which unwind through the same finally block.
            # (Throwing a real PipelineStoppedException stops Pester itself)
            Mock Start-Sleep { throw 'Interrupted' }
            { Get-PanLog -Device $D } | Should -Throw
            $script:TestFinished | Should -Be @(1)
         }
         It 'Does not stop the job on the device after logs are retrieved' {
            $null = Get-PanLog -Device $D
            $script:TestFinished.Count | Should -Be 0
         }
      }

      Context 'Multiple devices' {
         BeforeAll {
            $D2 = [PanDevice]::new()
            $D2.Name = 'MyFirewall02'
         }
         It 'Returns -Count logs per device when given an array' {
            $L = @(Get-PanLog -Device $D,$D2 -Count 10)
            $L.Count | Should -Be 20
            @($L | Where-Object { $_.Device.Name -eq 'MyFirewall01' }).Count | Should -Be 10
            @($L | Where-Object { $_.Device.Name -eq 'MyFirewall02' }).Count | Should -Be 10
            # Grouped by device, in the order given
            $L[0].Device.Name | Should -Be 'MyFirewall01'
            $L[19].Device.Name | Should -Be 'MyFirewall02'
         }
         It 'Returns -Count logs per device when piped' {
            $L = @($D,$D2 | Get-PanLog -Count 10)
            $L.Count | Should -Be 20
            ($L | Group-Object { $_.Device.Name }).Count | Should -Be 2
            $script:TestSubmitted.Device | Should -Be @('MyFirewall01','MyFirewall02')
         }
         It 'Converts -After using the time zone of each device' {
            # 18:00 UTC in January is 12:00 in America/Chicago and 10:00 in America/Los_Angeles
            $null = Get-PanLog -Device $D,$D2 -After ([DateTimeOffset]::new(2025,1,1,18,0,0,[TimeSpan]::Zero))
            $script:TestSubmitted[0].Query | Should -BeExactly "receive_time geq '2025/01/01 12:00:00'"
            $script:TestSubmitted[1].Query | Should -BeExactly "receive_time geq '2025/01/01 10:00:00'"
         }
         It 'Continues with the next device when a device returns an error' {
            $script:TestFailDevice = 'MyFirewall01'
            $L = @(Get-PanLog -Device $D,$D2 -Count 10 -ErrorVariable 'E' -ErrorAction SilentlyContinue)
            $E.Count | Should -BeGreaterThan 0
            $L.Count | Should -Be 10
            $L[0].Device.Name | Should -Be 'MyFirewall02'
         }
      }

      Context 'Errors' {
         It 'Writes an error and returns nothing when the submit is not successful' {
            Mock Invoke-PanXApi { return NewTestResponse -Xml '<response status="error" code="17"><msg><line>Invalid query</line></msg></response>' }
            $L = @(Get-PanLog -Device $D -Filter 'nonsense' -ErrorVariable 'E' -ErrorAction SilentlyContinue)
            $L.Count | Should -Be 0
            $E.Count | Should -BeGreaterThan 0
         }
      }
   }
}
