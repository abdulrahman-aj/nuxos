# One quiet notification when a NuxOS update is out, because Dux only looks for Flatpak's, or when
# none has come for long. To turn it off: systemd.user.timers.nuxos-update-notice.enable = false;
{ lib, pkgs, ... }:
{
  systemd.user.timers.nuxos-update-notice = {
    wantedBy = [ "graphical-session.target" ];
    # Persistent makes up for the time the computer was off, and after sleep a timer that is due
    # runs at once. The delay keeps all machines from asking in the same minute.
    timerConfig = { OnCalendar = "00/4:00"; RandomizedDelaySec = "1h"; Persistent = true; };
  };
  systemd.user.services.nuxos-update-notice = {
    description = "Tell the user when a NuxOS update is out";
    # A check that fails is tried twice more, 5 minutes apart. Right after sleep there is often no
    # network yet, and a laptop that is only opened for short whiles would never get to ask.
    startLimitIntervalSec = 3600;
    startLimitBurst = 3;
    unitConfig.ConditionGroup = "wheel"; # nobody else can update
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe (pkgs.writeShellApplication {
        name = "nuxos-update-notice";
        runtimeInputs = with pkgs; [ git jq libnotify ];
        text = builtins.readFile ./update-notice.sh;
      });
      StateDirectory = "nuxos";
      TimeoutStartSec = "2min"; # Git waits forever for a server that stops answering
      Restart = "on-failure";
      RestartSec = "5min";
    };
  };
}
