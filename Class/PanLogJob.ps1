class PanLogJob {
   # Log query job ID. Log query jobs are separate from the jobs (tasks) returned by Get-PanJob
   [Int] $Id
   # Log type: traffic, threat, system, etc.
   [String] $Type
   # Log filter submitted with the job, same syntax as the web interface Monitor tab
   [String] $Query
   # Number of logs requested
   [Int] $NLogs
   # Number of logs skipped
   [Int] $Skip
   # backward (newest first) or forward (oldest first)
   [String] $Direction
   # Parent PanDevice on which the job is running
   [PanDevice] $Device

   # Default Constructor
   PanLogJob() {
   }

   # ToString() Method
   [String] ToString() {
      return $this.Id
   } # End method
} # End class
