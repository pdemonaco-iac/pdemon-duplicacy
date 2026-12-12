# @summary Settings for a systemd timer, see systemd.timer(5) and systemd.time(7)
#
# `retries` and `retry_delay` (seconds) control how often a job which fails with
# a runtime error is run again, and how long it waits in between.
type Duplicacy::TimerEntry = Struct[
  on_calendar                => String[1],
  Optional[randomized_delay] => Variant[String[1], Integer[0]],
  Optional[accuracy]         => Variant[String[1], Integer[1]],
  Optional[retries]          => Integer[0],
  Optional[retry_delay]      => Integer[1],
]
