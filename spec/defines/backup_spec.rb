# frozen_string_literal: true

require 'spec_helper'

describe 'duplicacy::backup' do
  let(:title) { 'my-repo_default_daily-0130' }

  context 'Invaild email' do
    let(:params) do
      {
        'storage_name' => 'default',
        'repo_path' => '/backup/dir',
        'pref_dir' => '/backup/dir/.duplicacy',
        'user' => 'root',
        'email_recipient' => 'batman',
      }
    end

    it { is_expected.to compile.and_raise_error(%r{Invalid email address:}) }
  end

  # Missing cron
  context 'Missing cron schedule' do
    let(:params) do
      {
        'storage_name' => 'default',
        'repo_path' => '/backup/dir',
        'pref_dir' => '/backup/dir/.duplicacy',
        'user' => 'root',
        'email_recipient' => 'user@example.com',
      }
    end

    it { is_expected.to compile.and_raise_error(%r{A schedule entry must be specified in cron resource format!}) }
  end

  context 'Validate simple script' do
    let(:params) do
      {
        'storage_name' => 'default',
        'repo_path' => '/backup/dir',
        'pref_dir' => '/backup/dir/.duplicacy',
        'user' => 'root',
        'cron_entry' => {
          'hour' => '0',
        },
      }
    end

    it { is_expected.to compile.with_all_deps }

    # Check the cron entry
    it {
      is_expected.to contain_cron('backup-cron_my-repo_default_daily-0130').with(
        'ensure' => 'present',
        'command' => '/backup/dir/.duplicacy/puppet/scripts/backup_my-repo_default_daily-0130.sh',
        'user' => 'root',
        'hour' => '0',
      ).that_requires('File[backup-script_my-repo_default_daily-0130]')
    }

    # Check the basic parameters of the file
    it {
      is_expected.to contain_file('backup-script_my-repo_default_daily-0130').with(
        'ensure' => 'file',
        'path' => '/backup/dir/.duplicacy/puppet/scripts/backup_my-repo_default_daily-0130.sh',
        'owner' => 'root',
        'group' => 'root',
        'mode' => '0700',
      )
    }

    # Check the content
    it {
      is_expected.to contain_file('backup-script_my-repo_default_daily-0130').with_content(
        [
          '#!/bin/sh
#==== Constants
PATH="/usr/local/sbin:/usr/local/bin:/usr/bin:/bin"
# Without a session bus, the duplicacy keyring lookup starts a dbus-daemon which
# outlives the job, or hangs if HOME is unreadable
export DBUS_SESSION_BUS_ADDRESS="disabled:"
STORAGE_NAME="default"
JOB_NAME="my-repo_default_daily-0130"
TIMESTAMP=$(date +%Y-%m-%d_%H%M%S)

# Paths
REPO_DIR="/backup/dir"
PUPPET_DIR="/backup/dir/.duplicacy/puppet"
LOCK_DIR="${PUPPET_DIR}/locks"
LOG_DIR="${PUPPET_DIR}/logs"
SCRIPT_DIR="${PUPPET_DIR}/scripts"

# Config files
LOCK_FILE="${LOCK_DIR}/${STORAGE_NAME}.lock"
LOG_FILE="${LOG_DIR}/${STORAGE_NAME}_backup_${JOB_NAME}_${TIMESTAMP}.log"
LOG_PARSER="${SCRIPT_DIR}/log_summary.sh"

#==== Check for locks and aquire
acquire_backup_lock()
{
  # The kernel drops this lock when the job ends, however that happens. The file
  # itself is never removed, its presence does not mean the storage is locked.
  exec 9>>"${LOCK_FILE}" || exit 1

  # Timer jobs wait for their turn, all others abort if locked!
  if [ "${DUPLICACY_LOCK_WAIT}" = true ]
  then
    flock 9 || exit 1
  elif ! flock -n 9
  then
    echo "${STORAGE_NAME} is locked!" >&2
    exit 1
  fi

  # Capture backup name & PID
  echo "${JOB_NAME}: $$" > "${LOCK_FILE}"
}

#==== Run duplicacy, its output goes to the log
run_backup()
{
  duplicacy -log -background backup \
    -threads 1 >"${LOG_FILE}" 2>&1
}

#==== Main Routine

# Acquire the storage lock for this repo or abort
acquire_backup_lock

# Retrieve our credentials
. /backup/dir/.duplicacy/puppet/scripts/default.env

# Move to the root of the repository
cd "${REPO_DIR}" || exit 1

# Execute the backup. Timer jobs retry runtime errors, a job which starts right
# after a resume from sleep can run before the network is back.
ATTEMPT=1
while :
do
  run_backup
  RC="$?"
  if [ "${RC}" -lt 100 ] || [ "${ATTEMPT}" -gt "${DUPLICACY_RETRIES:-0}" ]
  then
    break
  fi

  # Keep the log of the failed attempt
  mv "${LOG_FILE}" "${LOG_FILE%.log}_attempt${ATTEMPT}.log"
  echo "${JOB_NAME}: attempt ${ATTEMPT} failed (${RC}), retrying in ${DUPLICACY_RETRY_DELAY:-60}s" >&2
  sleep "${DUPLICACY_RETRY_DELAY:-60}"
  ATTEMPT=$((ATTEMPT + 1))
done

# Report the result, this also releases the lock
exit "${RC}"
',
        ],
      )
    }
  end

  context 'Validate mail commands' do
    let(:params) do
      {
        'storage_name' => 'default',
        'repo_path' => '/backup/dir',
        'pref_dir' => '/backup/dir/.duplicacy',
        'user' => 'root',
        'email_recipient' => 'user@example.com',
        'cron_entry' => {
          'hour' => '*/6',
        },
      }
    end

    it { is_expected.to compile.with_all_deps }

    # Check the basic parameters of the file
    it {
      is_expected.to contain_file('backup-script_my-repo_default_daily-0130').with(
        'ensure' => 'file',
        'path' => '/backup/dir/.duplicacy/puppet/scripts/backup_my-repo_default_daily-0130.sh',
        'owner' => 'root',
        'group' => 'root',
        'mode' => '0700',
      )
    }

    # Check for the mail block
    it {
      is_expected.to contain_file('backup-script_my-repo_default_daily-0130').with_content(
        %r!^done

# Notify someone about what happened
MESSAGE=""
case "[$]{RC}" in
  0\)
    STATUS="Success"
    MESSAGE=[$]\("[$]{LOG_PARSER}" BACKUP "[$]{LOG_FILE}"\)
    INCLUDE_LOG=false
    ;;
  1\)
    STATUS="Failure"
    MESSAGE="Interrupted by user[.] See attached log[.]"
    INCLUDE_LOG=true
    ;;
  2\)
    STATUS="Failure"
    MESSAGE="Malformed arguments[.] See attached log[.]"
    INCLUDE_LOG=true
    ;;
  3\)
    STATUS="Failure"
    MESSAGE="Invalid argument value[.] See attached log[.]"
    INCLUDE_LOG=true
    ;;
  100\)
    STATUS="Failure"
    MESSAGE="Runtime error in Duplicacy code[.] See attached log[.]"
    INCLUDE_LOG=true
    ;;
  101\)
    STATUS="Failure"
    MESSAGE="Runtime error in an external dependency[.] See attached log[.]"
    INCLUDE_LOG=true
    ;;
  [*]\)
    STATUS="Unknown"
    MESSAGE="Return code - [$]{RC}[.] See attached log[.]"
    INCLUDE_LOG=true
    ;;
esac

if \[ "[$]{INCLUDE_LOG}" = true \]; then
  echo "[$]{MESSAGE}" [|] mutt -s "Duplicacy Backup [$]{JOB_NAME} - [$]{STATUS}" \\
    user@example.com -a "[$]{LOG_FILE}" 9>&-
else
  echo "[$]{MESSAGE}" [|] mutt -s "Duplicacy Backup [$]{JOB_NAME} - [$]{STATUS}" \\
    user@example.com 9>&-
fi$!m,
      )
    }
  end

  context 'Check hash option' do
    let(:params) do
      {
        'storage_name' => 'default',
        'repo_path' => '/backup/dir',
        'pref_dir' => '/backup/dir/.duplicacy',
        'user' => 'root',
        'cron_entry' => {
          'hour' => '0',
        },
        'threads' => 8,
        'hash_mode' => true,
      }
    end

    it { is_expected.to compile.with_all_deps }

    # Validate the backup command
    it {
      is_expected.to contain_file('backup-script_my-repo_default_daily-0130').with_content(
        %r!duplicacy -log -background backup \\\n    -hash \\\n    -threads 8 >"[$]{LOG_FILE}" 2>&1!m,
      )
    }
  end

  context 'Check limit rate option' do
    let(:params) do
      {
        'storage_name' => 'default',
        'repo_path' => '/backup/dir',
        'pref_dir' => '/backup/dir/.duplicacy',
        'user' => 'root',
        'cron_entry' => {
          'hour' => '0',
        },
        'threads' => 6,
        'limit_rate' => 512,
      }
    end

    it { is_expected.to compile.with_all_deps }

    # Validate the backup command
    it {
      is_expected.to contain_file('backup-script_my-repo_default_daily-0130').with_content(
        %r!duplicacy -log -background backup \\\n    -limit-rate 512 \\\n    -threads 6 >"[$]{LOG_FILE}" 2>&1!m,
      )
    }
  end

  context 'Check tag option' do
    let(:params) do
      {
        'storage_name' => 'default',
        'repo_path' => '/backup/dir',
        'pref_dir' => '/backup/dir/.duplicacy',
        'user' => 'root',
        'cron_entry' => {
          'hour' => '0',
        },
        'threads' => 4,
        'backup_tag' => 'daily-0000',
      }
    end

    it { is_expected.to compile.with_all_deps }

    # Validate the backup command
    it {
      is_expected.to contain_file('backup-script_my-repo_default_daily-0130').with_content(
        %r!duplicacy -log -background backup \\\n    -t daily-0000 \\\n    -threads 4 >"[$]{LOG_FILE}" 2>&1!m,
      )
    }
  end

  context 'Check alternate storage name w/ all options' do
    let(:params) do
      {
        'storage_name' => 'other_bucket',
        'repo_path' => '/my/super/safe/data',
        'pref_dir' => '/my/super/safe/data/.duplicacy',
        'user' => 'root',
        'cron_entry' => {
          'hour' => '0',
        },
        'hash_mode' => true,
        'limit_rate' => 1024,
        'threads' => 4,
        'backup_tag' => 'daily-0000',
      }
    end

    it { is_expected.to compile.with_all_deps }

    # Validate the backup command
    it {
      is_expected.to contain_file('backup-script_my-repo_default_daily-0130').with_content(
        %r!duplicacy -log -background backup \\\n    -hash \\\n    -limit-rate 1024 \\\n    -storage other_bucket \\\n    -t daily-0000 \\\n    -threads 4 >"[$]{LOG_FILE}" 2>&1!m,
      )
    }
  end

  context 'with the systemd scheduler' do
    let(:unit) { 'duplicacy-backup-my-repo_default_daily-0130' }
    let(:facts) { { service_provider: 'systemd' } }
    let(:timer_entry) { { 'on_calendar' => '*-*-* 01:30:00' } }
    let(:params) do
      {
        'storage_name' => 'default',
        'repo_path' => '/backup/dir',
        'user' => 'batman',
        'scheduler' => 'systemd',
        'timer_entry' => timer_entry,
      }
    end

    it { is_expected.to compile.with_all_deps }

    it 'runs the script from a oneshot service' do
      is_expected.to contain_file("/etc/systemd/system/#{unit}.service").with_content(<<~UNIT).that_notifies("Exec[#{unit} daemon-reload]")
        # This file is managed by Puppet (duplicacy module)
        [Unit]
        Description=#{unit}
        Wants=network-online.target
        After=network-online.target

        [Service]
        Type=oneshot
        User=batman
        # Several missed runs can start at once, so wait for the storage lock
        Environment=DUPLICACY_LOCK_WAIT=true
        # A job started on resume from sleep can run before the network is back
        Environment=DUPLICACY_RETRIES=3 DUPLICACY_RETRY_DELAY=60
        # SELinux can stop systemd from executing a script in a home directory directly
        ExecStart=/bin/bash "/backup/dir/.duplicacy/puppet/scripts/backup_my-repo_default_daily-0130.sh"
      UNIT
    end

    it 'enables a persistent timer' do
      is_expected.to contain_file("/etc/systemd/system/#{unit}.timer").with_content(<<~UNIT).that_notifies("Exec[#{unit} daemon-reload]")
        # This file is managed by Puppet (duplicacy module)
        [Unit]
        Description=Schedule for #{unit}

        [Timer]
        OnCalendar=*-*-* 01:30:00
        Persistent=true

        [Install]
        WantedBy=timers.target
      UNIT
      is_expected.to contain_exec("#{unit} daemon-reload").with_refreshonly(true)
      is_expected.to contain_service("#{unit}.timer").with(
        ensure: 'running',
        enable: true,
      ).that_subscribes_to("Exec[#{unit} daemon-reload]").that_requires('File[backup-script_my-repo_default_daily-0130]')
    end

    it 'passes the schedule to the private defines' do
      is_expected.to contain_duplicacy__job(unit).with_scheduler('systemd')
      is_expected.to contain_duplicacy__timer(unit).with_ensure('present')
    end

    it 'removes the cron entry' do
      is_expected.to contain_cron('backup-cron_my-repo_default_daily-0130').with(
        ensure: 'absent',
        user: 'batman',
      )
    end

    context 'with a delay and accuracy' do
      let(:timer_entry) { super().merge('randomized_delay' => '5m', 'accuracy' => 1) }

      it { is_expected.to contain_file("/etc/systemd/system/#{unit}.timer").with_content(%r{^RandomizedDelaySec=5m\nAccuracySec=1$}) }
    end

    context 'with retry settings' do
      let(:timer_entry) { super().merge('retries' => 0, 'retry_delay' => 15) }

      it { is_expected.to contain_file("/etc/systemd/system/#{unit}.service").with_content(%r{^Environment=DUPLICACY_RETRIES=0 DUPLICACY_RETRY_DELAY=15$}) }
    end

    context 'with special characters in the path and title' do
      let(:title) { 'my repo/daily' }
      let(:params) { super().merge('repo_path' => '/a "b"\\c/50%/$HOME') }

      it 'uses the same unit name throughout' do
        unit = 'duplicacy-backup-my-repo-daily'
        is_expected.to contain_file("/etc/systemd/system/#{unit}.timer")
        is_expected.to contain_exec("#{unit} daemon-reload")
        is_expected.to contain_service("#{unit}.timer")
      end

      it 'escapes the arguments and replaces characters in the unit name' do
        is_expected.to contain_file('/etc/systemd/system/duplicacy-backup-my-repo-daily.service')
          .with_content(%r{^ExecStart=/bin/bash "/a \\"b\\"\\\\c/50%%/\$\$HOME/\.duplicacy/puppet/scripts/})
      end
    end

    context 'without crontab' do
      let(:facts) { super().merge(duplicacy_crontab: false) }

      it { is_expected.to compile.with_all_deps }
      it { is_expected.not_to contain_cron('backup-cron_my-repo_default_daily-0130') }
    end

    context 'without a timer entry' do
      let(:params) { super().reject { |key, _| key == 'timer_entry' } }

      it { is_expected.to compile.and_raise_error(%r{a timer_entry must be specified}) }
    end

    context 'when the host does not run systemd' do
      let(:facts) { { service_provider: 'openrc' } }

      it { is_expected.to compile.and_raise_error(%r{requires a host running systemd}) }
    end

    context 'when switched back to cron' do
      let(:params) { super().merge('scheduler' => 'cron', 'cron_entry' => { 'hour' => '1' }) }

      it { is_expected.to compile.with_all_deps }
      it { is_expected.to contain_cron('backup-cron_my-repo_default_daily-0130').with_ensure('present') }

      it 'stops the timer before removing the units' do
        is_expected.to contain_service("#{unit}.timer").with(ensure: 'stopped', enable: false)
        %w[service timer].each do |type|
          is_expected.to contain_file("/etc/systemd/system/#{unit}.#{type}")
            .with_ensure('absent')
            .that_requires("Service[#{unit}.timer]")
            .that_notifies("Exec[#{unit} daemon-reload]")
        end
      end
    end

    context 'when cron is used without systemd' do
      let(:facts) { { service_provider: 'openrc' } }
      let(:params) { super().merge('scheduler' => 'cron', 'cron_entry' => { 'hour' => '1' }) }

      it { is_expected.to compile.with_all_deps }
      it { is_expected.not_to contain_service("#{unit}.timer") }
    end
  end
end
