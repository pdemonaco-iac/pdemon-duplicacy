# frozen_string_literal: true

# Whether the `crontab` command exists on this host. The cron resource type
# fails without it, even when only removing an entry.
Facter.add(:duplicacy_crontab) do
  setcode { !Facter::Core::Execution.which('crontab').nil? }
end
