# @summary Prune schedule entry
type Duplicacy::PruneSchedule = Struct[
  schedules                 => Hash[String, Duplicacy::PruneScheduleEntry],
  Optional[scheduler]       => Duplicacy::Scheduler,
  Optional[exhaustive]      => Boolean,
  keep_ranges               => Array[Duplicacy::KeepRange],
  Optional[backup_tags]     => Array[String],
  Optional[threads]         => Integer,
  Optional[email_recipient] => Duplicacy::EmailRecipient,
]
