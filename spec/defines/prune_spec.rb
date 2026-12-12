# frozen_string_literal: true

require 'spec_helper'

describe 'duplicacy::prune' do
  let(:title) { 'my-repo_retain-all-30d' }
  let(:params) do
    {
      default_id: 'my-repo',
      repo_path: '/backup/dir',
      pref_dir: '/backup/dir/.duplicacy',
      user: 'root',
    }
  end

  # Missing cron
  context 'Missing cron schedule' do
    it { is_expected.to compile.and_raise_error(%r{At least one schedule entry must be specified!}) }
  end

  # Missing keep
  context 'Missing keep range' do
    before do
      params.merge!(
        schedules: {
          'daily-prune' => {
            repo_id: 'my-repo',
            cron_entry: {
              hour: '0',
            },
          },
        },
      )
    end

    it { is_expected.to compile.and_raise_error(%r{At least one keep range must be specified!}) }
  end

  context 'simple daily prune' do
    before do
      params.merge!(
        schedules: {
          'daily-prune' => {
            repo_id: 'my-repo',
            cron_entry: {
              hour: '0',
            },
          },
        },
        keep_ranges: [
          { interval: 0, min_age: 30 },
        ],
        threads: 2,
      )
    end

    it 'compiles' do
      is_expected.to compile.with_all_deps
    end

    it 'creates a cron entry for each schedule' do
      params[:schedules].each do |schedule_name, schedule|
        repo_id = schedule[:repo_id]
        is_expected.to contain_cron("prune-cron_#{title}_#{schedule_name}").with(
          'ensure' => 'present',
          'command' => "#{params[:pref_dir]}/puppet/scripts/prune_#{title}.sh -i #{repo_id} -s default",
          'user' => params[:user],
          'hour' => '0',
        ).that_requires("File[prune-script_#{title}]")
      end
    end

    it 'prune script contains the correct parameters' do
      is_expected.to contain_file("prune-script_#{title}").with(
        ensure: 'file',
        path: "#{params[:pref_dir]}/puppet/scripts/prune_#{title}.sh",
        owner: params[:user],
        group: params[:user],
        mode: '0700',
        content: [
          '#!/bin/bash
#==== Constants
PATH="/usr/local/sbin:/usr/local/bin:/usr/bin:/bin"
# Without a session bus, the duplicacy keyring lookup starts a dbus-daemon which
# outlives the job, or hangs if HOME is unreadable
export DBUS_SESSION_BUS_ADDRESS="disabled:"
TIMESTAMP=$(date +%Y-%m-%d_%H%M%S)

# Paths
REPO_DIR="/backup/dir"
PUPPET_DIR="/backup/dir/.duplicacy/puppet"
LOCK_DIR="${PUPPET_DIR}/locks"
LOG_DIR="${PUPPET_DIR}/logs"
SCRIPT_DIR="${PUPPET_DIR}/scripts"

#==== Print Error Message
function echoerr()
{
    printf "%s\n" "$*" >&2;
    exit 1
}

#==== Check for locks and aquire
function acquire_backup_lock()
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
    echoerr "${0}: ${STORAGE_NAME} is locked!"
  fi

  # Capture backup name & PID
  echo "${JOB_NAME}: $$" > "${LOCK_FILE}"
}

#==== Parse Arguments
function parse_arguments()
{
  while (( "$#" ));
  do
    case "$1" in
      -i|--id)
        REPO_ID=$2
        shift 2
        ;;
      -s|--storage)
        STORAGE_NAME=$2
        shift 2
        ;;
      -*)
        echoerr "${0}: Unsupported flag ${1}"
        ;;
    esac
  done

  if [ -z "${STORAGE_NAME}" ];
  then
    echoerr "${0}: STORAGE_NAME is mandatory!"
  fi

  if [ -z "${REPO_ID}" ];
  then
    echoerr "${0}: REPO_ID is mandatory!"
  fi

  JOB_NAME="${REPO_ID}_${STORAGE_NAME}_prune"
  LOCK_FILE="${LOCK_DIR}/${STORAGE_NAME}.lock"
  LOG_FILE="${LOG_DIR}/${JOB_NAME}_${TIMESTAMP}.log"
}

#==== Run duplicacy, its output goes to the log
run_prune()
{
  duplicacy -log -background prune \
    -id "${REPO_ID}" \
    -storage "${STORAGE_NAME}" \
    -keep 0:30 \
    -threads 2 >"${LOG_FILE}" 2>&1
}

#==== Main Routine

# Record the parameters
# shellcheck disable=SC2068
parse_arguments $@

# Acquire the storage lock for this repo or abort
acquire_backup_lock

# Retrieve our credentials
. "/backup/dir/.duplicacy/puppet/scripts/${STORAGE_NAME}.env"

# Move to the root of the repository
cd "${REPO_DIR}" || exit 1

# Execute the prune. Timer jobs retry runtime errors, a job which starts right
# after a resume from sleep can run before the network is back.
ATTEMPT=1
while :
do
  run_prune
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
    end

    context 'Validate mail commands' do
      before do
        params.merge!(
          email_recipient: 'user@example.com',
        )
      end

      it { is_expected.to compile.with_all_deps }

      # Check for the mail block
      it 'adds the mail block' do
        is_expected.to contain_file("prune-script_#{title}").with_content(
          %r!^done

# Notify someone about what happened
LOG_PARSER="[$]{SCRIPT_DIR}/log_summary.sh"
MESSAGE=""
case "[$]{RC}" in
  0\)
    STATUS="Success"
    MESSAGE=\$\("\${LOG_PARSER}" PRUNE "\${LOG_FILE}"\)
    ;;
  1\)
    STATUS="Failure"
    MESSAGE="Interrupted by user[.] See attached log[.]"
    ;;
  2\)
    STATUS="Failure"
    MESSAGE="Malformed arguments[.] See attached log[.]"
    ;;
  3\)
    STATUS="Failure"
    MESSAGE="Invalid argument value[.] See attached log[.]"
    ;;
  100\)
    STATUS="Failure"
    MESSAGE="Runtime error in Duplicacy code[.] See attached log[.]"
    ;;
  101\)
    STATUS="Failure"
    MESSAGE="Runtime error in an external dependency[.] See attached log[.]"
    ;;
  [*]\)
    STATUS="Unknown"
    MESSAGE="Return code - [$]{RC}[.] See attached log[.]"
    ;;
esac
echo "[$]{MESSAGE}" [|] mutt -s "Duplicacy [$]{JOB_NAME} - [$]{STATUS}" user@example[.]com -a "[$]{LOG_FILE}" 9>&-$!m,
        )
      end
    end

    context 'Enable Exhaustive Mode' do
      before do
        params.merge!(
          exhaustive: true,
        )
      end

      it { is_expected.to compile.with_all_deps }

      # Validate the backup command
      it 'must contain the exhaustive statement' do
        content = catalogue.resource('file', "prune-script_#{title}").send(:parameters)[:content]
        expect(content).to match(%r{duplicacy -log -background prune \\\n})
        expect(content).to match(%r!\n    -id "[$]{REPO_ID}" \\\n!)
        expect(content).to match(%r!\n    -storage "[$]{STORAGE_NAME}" \\\n!)
        expect(content).to match(%r{\n    -keep 0:30 \\\n})
        expect(content).to match(%r{\n    -exhaustive \\\n})
        expect(content).to match(%r!\n    -threads 2 >"[$]{LOG_FILE}" 2>&1!)
      end
    end

    context 'Check the tag list option' do
      before do
        params.merge!(
          backup_tags: %w[
            daily
            hourly
          ],
        )
      end

      it { is_expected.to compile.with_all_deps }

      it 'must contain both provided tag options' do
        content = catalogue.resource('file', "prune-script_#{title}").send(:parameters)[:content]
        expect(content).to match(%r{duplicacy -log -background prune \\\n})
        expect(content).to match(%r!\n    -id "[$]{REPO_ID}" \\\n!)
        expect(content).to match(%r!\n    -storage "[$]{STORAGE_NAME}" \\\n!)
        expect(content).to match(%r{\n    -keep 0:30 \\\n})
        expect(content).to match(%r{\n    -t daily \\\n})
        expect(content).to match(%r{\n    -t hourly \\\n})
        expect(content).to match(%r!\n    -threads 2 >"[$]{LOG_FILE}" 2>&1!)
      end
    end

    context 'alternate storage name with all options' do
      before do
        params.merge!(
          schedules: {
            'daily-prune' => {
              repo_id: 'my-repo',
              storage_name: 'default',
              cron_entry: {
                hour: '0',
              },
            },
            'daily-prune-other' => {
              repo_id: 'my-repo',
              storage_name: 'other_bucket',
              cron_entry: {
                hour: '0',
              },
            },
          },
          keep_ranges: [
            { interval: 0, min_age: 30 },
            { interval: 7, min_age: 7 },
          ],
          backup_tags: %w[
            daily
            hourly
          ],
          exhaustive: true,
          email_recipient: 'user@example.com',
        )
      end

      it { is_expected.to compile.with_all_deps }

      it 'backup command contains all desired options' do
        content = catalogue.resource('file', "prune-script_#{title}").send(:parameters)[:content]
        expect(content).to match(%r{\n  duplicacy -log -background prune \\\n})
        expect(content).to match(%r!\n    -id "[$]{REPO_ID}" \\\n!)
        expect(content).to match(%r!\n    -storage "[$]{STORAGE_NAME}" \\\n!)
        expect(content).to match(%r{\n    -keep 0:30 \\\n})
        expect(content).to match(%r{\n    -keep 7:7 \\\n})
        expect(content).to match(%r{\n    -exhaustive \\\n})
        expect(content).to match(%r{\n    -t daily \\\n})
        expect(content).to match(%r{\n    -t hourly \\\n})
        expect(content).to match(%r!\n    -threads 2 >"[$]{LOG_FILE}" 2>&1!)
      end

      it 'creates a cron entry for each schedule' do
        params[:schedules].each do |schedule_name, schedule|
          repo_id = schedule[:repo_id]
          storage_name = schedule[:storage_name]
          is_expected.to contain_cron("prune-cron_#{title}_#{schedule_name}").with(
            'ensure' => 'present',
            'command' => "#{params[:pref_dir]}/puppet/scripts/prune_#{title}.sh -i #{repo_id} -s #{storage_name}",
            'user' => params[:user],
            'hour' => '0',
          ).that_requires("File[prune-script_#{title}]")
        end
      end
    end
  end

  context 'with an email recipient' do
    before do
      params.merge!(
        schedules: { 'daily-prune' => { cron_entry: { hour: '0' } } },
        keep_ranges: [{ interval: 0, min_age: 30 }],
        email_recipient: 'me@example.com',
      )
    end

    it 'captures the exit code before running anything else' do
      is_expected.to contain_file("prune-script_#{title}").with_content(
        %r{\n  run_prune\n  RC="\$\?"\n},
      )
    end
  end

  context 'with the systemd scheduler' do
    let(:facts) { { service_provider: 'systemd' } }
    let(:params) do
      super().merge(
        scheduler: 'systemd',
        schedules: {
          'daily-prune' => { timer_entry: { on_calendar: 'daily' } },
          'daily-prune-other' => { repo_id: 'other-repo', storage_name: 'alt', timer_entry: { on_calendar: 'weekly' } },
        },
        keep_ranges: [{ interval: 0, min_age: 30 }],
      )
    end

    it { is_expected.to compile.with_all_deps }

    {
      'daily-prune' => %w[daily my-repo default],
      'daily-prune-other' => %w[weekly other-repo alt],
    }.each do |schedule, (on_calendar, repo_id, storage)|
      it "creates a timer and removes the cron entry for #{schedule}" do
        unit = "duplicacy-prune-#{title}-#{schedule}"
        puppet_dir = '/backup/dir/.duplicacy/puppet'
        is_expected.to contain_file("/etc/systemd/system/#{unit}.service").with_content(
          %r{^ExecStart=/bin/bash "#{puppet_dir}/scripts/prune_#{title}.sh" "-i" "#{repo_id}" "-s" "#{storage}"$},
        )
        is_expected.to contain_file("/etc/systemd/system/#{unit}.timer").with_content(%r{^OnCalendar=#{on_calendar}$})
        is_expected.to contain_duplicacy__job(unit).that_requires("File[prune-script_#{title}]")
        is_expected.to contain_duplicacy__timer(unit).with_user('root')
        is_expected.to contain_exec("#{unit} daemon-reload").with_refreshonly(true)
        is_expected.to contain_service("#{unit}.timer").with(ensure: 'running', enable: true)
        is_expected.to contain_cron("prune-cron_#{title}_#{schedule}").with_ensure('absent')
      end
    end

    context 'when the host does not run systemd' do
      let(:facts) { { service_provider: 'openrc' } }

      it { is_expected.to compile.and_raise_error(%r{requires a host running systemd}) }
    end

    context 'with the cron scheduler and no cron entry' do
      let(:params) { super().merge(scheduler: 'cron') }

      it { is_expected.to compile.and_raise_error(%r{Schedule daily-prune missing cron entry!}) }
    end
  end
end
