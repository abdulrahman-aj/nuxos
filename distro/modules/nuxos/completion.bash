# bash-completion loads this at the first Tab after `nuxos`.
_nuxos() {
    # Not `compgen -W`, which reads the names as shell code: one with a quote hides all after it.
    mapfile -t COMPREPLY < <(command nuxos complete "${COMP_WORDS[@]:1:COMP_CWORD}" | typed=$2 awk 'index($0, ENVIRON["typed"]) == 1')
    [[ ${COMP_WORDS[1]} != run ]] || ((COMP_CWORD < 3)) || compopt -o default # files, for the program
}
complete -F _nuxos nuxos
