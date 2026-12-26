complete -c nuxos -f -a '(command nuxos complete (commandline -opc)[2..] (commandline -ct))'
complete -c nuxos -n '__fish_seen_subcommand_from run; and test (count (commandline -opc)) -ge 3' -F
