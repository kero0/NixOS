{
  my = {
    deploy.remoteBuild = false;
    server = {
      enable = true;
      minimal = true;
      hardening.enable = true;
    };
  };
}
