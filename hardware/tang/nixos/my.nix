{
  my = {
    autoUpgrade = {
      enable = true;
      allowReboot = true;
    };
    deploy.remoteBuild = false;
    server = {
      enable = true;
      minimal = true;
    };
  };
}
