# @summary Backup schedule for a given storage target
type Duplicacy::BackupSchedule = Struct[
  storage_name              => String,
  Optional[scheduler]       => Duplicacy::Scheduler,
  Optional[cron_entry]      => Duplicacy::ScheduleEntry,
  Optional[timer_entry]     => Duplicacy::TimerEntry,
  Optional[backup_tag]      => String,
  Optional[threads]         => Integer,
  Optional[hash_mode]       => Boolean,
  Optional[limit_rate]      => Integer,
  Optional[email_recipient] => String,
]
