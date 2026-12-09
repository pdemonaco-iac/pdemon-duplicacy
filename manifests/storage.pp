# Each repository must have at least one storage backend defined. This
# define handles the initialization of a repository against a specific backend.
#
# @summary This initializes a storage backend for a particular duplicacy repository.
#
# @example Fully configured with all options set
#   duplicacy::storage { 'my-repo_default':
#     storage_name         => 'default',
#     repo_id              => 'my-repo',
#     repo_path            => '/mnt/backup/my/directory',
#     target               => {
#       url                => 'b2://duplicacy-primary',
#       b2_id      => 'my-account-id-here',
#       b2_app_key => 'this-app-key-here',
#     },
#     encryption    => {
#       password    => 'super-secret-password',
#       iterations  => 16384,
#     },
#     chunk_parameters => {
#       size   => 4194304,
#       max    => 16777216,
#       min    => 1048576,
#     },
#   }
#
# @param storage_name
#   Name of this particular storage backend as referenced by duplicacy for this
#   specific repository. Note that the backend named 'default' is the primary.
#
# @param repo_id
#   ID referencing this repository on the target storage backend. 
#
# @param repo_path
#   Directory in which this particular repository resides on this machine. 
#
# @param user
#   User to whom this repository belongs.
#
# @param encryption
#   This hash includes two key parameters related to encryption.
#   * `password` - this is the password used to encrypt the config file
#   * `iterations` - the number of iterations to generate the block password.
#
#   @note `iterations` is optional and defaults to 16384, however, password must
#   be set.
# 
#   If this hash is absent the data will not be encrypted.
#   See https://github.com/gilbertchen/duplicacy/wiki/Encryption for more
#   details.
#
# @param target
#   Hash containing a number of details for the target system. Currently only b2
#   is supported by this module.
#   * 'url' - the url to provide to the init command
#
#   b2 specific arguments
#   * `b2_id` - ID from your b2 account
#   * `b2_app_key` - the application key you generated for this bucket
#
# @param chunk_parameters
#   This hash includes three parameters defining how chunks are handled. The
#   entire hash is optional, as are the sub components.
#   * `size` - The target size of each chunk - defaults to 4M
#   * `max` - largest possible chunk size - defaults to $size * 4
#   * `min` - smallest possible chunk size - defaults to $size / 4
define duplicacy::storage (
  String[1] $storage_name,
  String[1] $repo_id,
  Stdlib::Absolutepath $repo_path,
  String[1] $user,
  Duplicacy::StorageTargetType $target,
  Optional[Duplicacy::StorageEncryption] $encryption         = undef,
  Optional[Duplicacy::StorageChunkParams] $chunk_parameters  = undef,
) {
  # Declare the base command
  if ($storage_name == 'default') {
    $env_prefix = 'DUPLICACY'
  } else {
    $upper_case_storage_name = upcase($storage_name)
    $env_prefix = "DUPLICACY_${upper_case_storage_name}"
  }

  # Process encryption parameters
  if $encryption {
    # Extract the password, this is mandatory
    if 'password' in $encryption {
      $password = $encryption['password']
      $env_encryption = ["${env_prefix}_PASSWORD=${password}"]
      if $password =~ /(["'])/ {
        fail("Storage '${storage_name}': Password includes unsupported character ${1}")
      }
    } else {
      fail("Storage '${storage_name}': Password mandatory when encryption is enabled!")
    }

    if 'iterations' in $encryption {
      $iterations = $encryption['iterations']
      $cmd_encryption = " -e -iterations ${iterations}"
    } else {
      $cmd_encryption = ' -e'
    }
  } else {
    $password = undef
    $cmd_encryption = ''
    $env_encryption = []
  }

  # Process chunk arguments
  if $chunk_parameters {
    # Default the size to 4 MiB
    if 'size' in $chunk_parameters {
      $chunk_size = $chunk_parameters['size']
    } else {
      $chunk_size = 4194304
    }

    # Default the max to size * 4

    if 'max' in $chunk_parameters {
      $chunk_size_max = $chunk_parameters['max']
    } else {
      $chunk_size_max = $chunk_size * 4
    }

    # Default the min to size / 4
    if 'min' in $chunk_parameters {
      $chunk_size_min = $chunk_parameters['min']
    } else {
      $chunk_size_min = $chunk_size / 4
    }
    $cmd_chunks = " -c ${chunk_size} -max ${chunk_size_max} -min ${chunk_size_min}"
  } else {
    $cmd_chunks = ''
  }

  # Process storage URL
  if empty($target) {
    fail('$target is mandatory!')
  }

  # Capture the URL type
  if 'url' in $target {
    $storage_url = $target['url']
  } else {
    fail('$url subkey of $target is mandatory!')
  }

  # Determine the backend type
  # See https://github.com/gilbertchen/duplicacy/wiki/Storage-Backends for
  # details
  case $storage_url {
    /^b2:/: {
      if !('b2_id' in $target) {
        fail("\$b2_id is mandatory for ${storage_url}")
      } elsif !('b2_app_key' in $target) {
        fail("\$b2_app_key is mandatory for ${storage_url}")
      }
      $b2_id = $target['b2_id']
      $b2_app_key = $target['b2_app_key']

      # Command Components
      $env_storage = [
        "${env_prefix}_B2_ID=${b2_id}",
        "${env_prefix}_B2_KEY=${b2_app_key}",
      ]
      $cmd_args = " ${repo_id} ${storage_url}"

      # Config file for other commands
      $file_template = 'duplicacy/b2.env.epp'
      $file_argument = {
        'storage_name' => upcase($storage_name),
        'password'     => $password,
        'b2_id'        => $b2_id,
        'b2_app_key'   => $b2_app_key,
      }
    }
    default: {
      fail("Unrecognized url: ${storage_url}")
    }
  }

  # Create the environment file
  file { "env_${repo_id}_${storage_name}":
    ensure  => file,
    path    => "${repo_path}/.duplicacy/puppet/scripts/${storage_name}.env",
    content => epp($file_template, $file_argument),
    owner   => $user,
    group   => $user,
    mode    => '0600',
  }

  # Log file target
  $cmd_log_args = " > \
    ${repo_path}/.duplicacy/puppet/logs/${repo_id}_init.log"

  # Load environment. Without a session bus, duplicacy's keyring lookup starts
  # one, and as a user other than root it hangs on root's HOME.
  $env = $env_encryption + $env_storage + ['DBUS_SESSION_BUS_ADDRESS=disabled:']

  # Initialize the storage for this repository
  if $env_prefix =~ /DUPLICACY$/ {
    $cmd_base = 'duplicacy init'
    $repo_init_command = "${cmd_base}${cmd_encryption}${cmd_chunks}${cmd_args}"
    exec { "init_${repo_id}":
      command     => "${repo_init_command}${cmd_log_args}",
      path        => '/usr/local/sbin:/usr/local/bin:/usr/bin:/bin',
      cwd         => $repo_path,
      creates     => "${repo_path}/.duplicacy/preferences",
      environment => $env,
      user        => $user,
    }
  } else {
    $cmd_base = 'duplicacy add'
    $repo_add_command = "${cmd_base}${cmd_encryption}${cmd_chunks} ${storage_name}${cmd_args}"

    # Build the test command to check if the storage has already been added to
    # the preferences file
    $test_storage_presence = @("EOT"/L$)
      test 0 -eq $(sed -e 's/"//g' "${repo_path}/.duplicacy/preferences" | \
      awk '/name/ {print \$2}' | \
      grep "${storage_name}" | wc -l)
      |-EOT
    exec { "add_${repo_id}_${storage_name}":
      command     => "${repo_add_command}${cmd_log_args}",
      path        => '/usr/local/sbin:/usr/local/bin:/usr/bin:/bin',
      cwd         => $repo_path,
      environment => $env,
      user        => $user,
      onlyif      => [
        "test -f ${repo_path}/.duplicacy/preferences",
        $test_storage_presence,
      ],
    }
  }
}
