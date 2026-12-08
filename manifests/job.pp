# Launches a script through the selected scheduler and removes whatever the
# other scheduler was running for the same job, so a host never runs both.
#
# @summary Schedules a single backup or prune job
#
# @api private
#
# @param scheduler
#   Mechanism used to launch the job.
#
# @param cron_title
#   Title of the cron resource for this job.
#
# @param user
#   User who runs the job.
#
# @param command
#   Script to run followed by its arguments.
#
# @param cron_entry
#   Schedule used by the `cron` scheduler.
#
# @param timer_entry
#   Schedule used by the `systemd` scheduler.
define duplicacy::job (
  Duplicacy::Scheduler $scheduler,
  String[1] $cron_title,
  String[1] $user,
  Array[String[1], 1] $command,
  Duplicacy::ScheduleEntry $cron_entry         = {},
  Optional[Duplicacy::TimerEntry] $timer_entry = undef,
) {
  assert_private()

  $has_systemd = $facts['service_provider'] == 'systemd'

  if $scheduler == 'systemd' {
    unless $has_systemd {
      fail("${name}: the 'systemd' scheduler requires a host running systemd!")
    }
    unless $timer_entry {
      fail("${name}: a timer_entry must be specified for the 'systemd' scheduler!")
    }

    duplicacy::timer { $name:
      user        => $user,
      command     => $command,
      timer_entry => $timer_entry,
    }

    # The cron type fails on hosts without crontab, where there is also nothing
    # to remove.
    unless $facts['duplicacy_crontab'] == false {
      cron { $cron_title:
        ensure => absent,
        user   => $user,
      }
    }
  } else {
    cron { $cron_title:
      ensure  => present,
      command => $command.join(' '),
      user    => $user,
      *       => $cron_entry,
    }

    if $has_systemd {
      duplicacy::timer { $name:
        ensure => absent,
      }
    }
  }
}
