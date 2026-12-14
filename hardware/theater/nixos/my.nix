{
  system.autoUpgrade.operation = "boot";
  my = {
    autoUpgrade.enable = true;
    fonts.enable = true;
    gaming.enable = true;
    server.enable = true;
    services.basic.enable = true;
    user.passwordHash = null;
  };
}
