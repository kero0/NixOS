{
  lib,
  config,
  ...
}:
let
  inherit (lib) mkIf;
in
{
  config = mkIf config.my.home.noctalia.enable {
    programs.noctalia.settings = {
      weather = {
        enabled = false;
      };

      calendar = {
        enabled = true;
        account.ics_merger = {
          type = "ics";
          name = "ICS Merger";
          server_url = "https://ics-merger.whvdjsi.duckdns.org/api/calendars/merged.ics";
        };
      };
    };
  };
}
