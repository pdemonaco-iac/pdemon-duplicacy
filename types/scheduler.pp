# @summary Mechanism used to launch scheduled jobs
type Duplicacy::Scheduler = Enum['cron', 'systemd']
