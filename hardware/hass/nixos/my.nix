{
  my = {
    autoUpgrade = {
      enable = true;
      allowReboot = true;
    };
    server.enable = true;
    services.adguardserver = {
      enable = true;
      openPorts = true;
    };
  };
}
