# bash-completion loads this at the first Tab after `nuxos`.
_nuxos() {
    local cur words cword
    _comp_get_words -n = cur words cword
    # Not `compgen -W`, which reads the names as shell code: one with a quote hides all after it.
    mapfile -t COMPREPLY < <(command nuxos complete "${words[@]:1:cword}" | typed=$cur awk 'index($0, ENVIRON["typed"]) == 1')
    [[ ${COMPREPLY[0]-} != --join-group= ]] || compopt -o nospace
    [[ ${COMP_WORDS[1]} != run ]] || ((COMP_CWORD < 3)) || compopt -o default # files, for the program
}
complete -F _nuxos nuxos
