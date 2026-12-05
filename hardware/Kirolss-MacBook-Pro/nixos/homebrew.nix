{
  config,
  ...
}:
{
  homebrew = {
    enable = true;
    prefix = "/opt/homebrew";
    greedyCasks = true;
    casks = [
      "bambu-studio"
      "google-chrome"
      "hammerspoon"
      "maccy"
      "the-unarchiver"
      "unnaturalscrollwheels"
      "vivaldi"
      "vlc"
    ];
  };
  environment.systemPath = [ "${config.homebrew.prefix}/bin" ];
}
