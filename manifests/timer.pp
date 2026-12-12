# Manages the `<title>.service` and `<title>.timer` pair which runs a single
# duplicacy job. Characters which aren't valid in a unit name are replaced with
# `-`.
#
# @summary Runs a job from a systemd timer, catching up on missed runs
#
# @api private
#
# @param ensure
#   Whether the units should exist.
#
# @param user
#   User who runs the job.
#
# @param command
#   Script to run followed by its arguments.
#
# @param timer_entry
#   When to run the job.
define duplicacy::timer (
  Enum['present', 'absent'] $ensure            = 'present',
  Optional[String[1]] $user                    = undef,
  Optional[Array[String[1], 1]] $command       = undef,
  Optional[Duplicacy::TimerEntry] $timer_entry = undef,
) {
  assert_private()

  $unit = regsubst($name, '[^a-zA-Z0-9:_.-]', '-', 'G')
  $service_file = "/etc/systemd/system/${unit}.service"
  $timer_file = "/etc/systemd/system/${unit}.timer"

  exec { "${unit} daemon-reload":
    command     => 'systemctl daemon-reload',
    path        => ['/usr/bin', '/bin'],
    refreshonly => true,
  }

  if $ensure == 'present' {
    $service_arguments = {
      'description' => $name,
      'user'        => $user,
      'command'     => $command,
      'retries'     => $timer_entry['retries'].lest || { 3 },
      'retry_delay' => $timer_entry['retry_delay'].lest || { 60 },
    }
    $timer_arguments = {
      'description' => $name,
      'timer_entry' => $timer_entry,
    }

    file { default:
      ensure => file,
      owner  => 'root',
      group  => 'root',
      mode   => '0644',
      notify => Exec["${unit} daemon-reload"],
      ;
      $service_file:
        content => epp('duplicacy/job.service.epp', $service_arguments),
      ;
      $timer_file:
        content => epp('duplicacy/job.timer.epp', $timer_arguments),
      ;
    }

    service { "${unit}.timer":
      ensure    => running,
      enable    => true,
      subscribe => Exec["${unit} daemon-reload"],
    }
  } else {
    service { "${unit}.timer":
      ensure => stopped,
      enable => false,
    }

    file { [$service_file, $timer_file]:
      ensure  => absent,
      require => Service["${unit}.timer"],
      notify  => Exec["${unit} daemon-reload"],
    }
  }
}
