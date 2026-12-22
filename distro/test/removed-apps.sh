# opens SYSTEM-PATH MIMEAPPS TYPE APP: APP is what opens TYPE for a user with no settings of their own.
export HOME=$TMPDIR XDG_CONFIG_DIRS=$PWD/xdg
path=$PATH
opens() {
    mkdir -p xdg && ln -sfn "$2" xdg/mimeapps.list
    # PATH, because gio skips an app whose command it can't find.
    export PATH=$path:$1/bin XDG_DATA_DIRS=$1/share
    got=$(gio mime "$3" | sed -n '1s/.*: //p')
    echo "$3: $got"
    [[ $got == "$4" ]] || { echo "wanted $4"; exit 1; }
}
