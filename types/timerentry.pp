# @summary Settings for a systemd timer, see systemd.timer(5) and systemd.time(7)
type Duplicacy::TimerEntry = Struct[
  on_calendar                => String[1],
  Optional[randomized_delay] => Variant[String[1], Integer[0]],
  Optional[accuracy]         => Variant[String[1], Integer[1]],
]
