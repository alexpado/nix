# Akio's NixOS Configuration

This configuration is heavily dependent on `preferences.nix` which, as the name suggest, is my own collection of preferences.

Still, it is perfectly fine to use it as-is, but you probably want to change it a bit.

After importing `preferences.nix`, in your `configuration.nix`:
```nix

  preferences = {
    name  = "your_host_name";
    tmpfs = true; # Use RAM as /tmp

    developer = { # Git config
      name  = "Your Magnificent Name";
      email = "yourmail@example.com";
      keyid = "Your [SC] key id to sign commits";
    };

    yubikey = {
      enable              = true;
      lock-when-unplugged = true;
      luks-disk-uuid      = "5e258dd9-40db-4a0f-aeb2-39d125c4e29b"; # change this to your encrypted disk uuid here
    };

    docker = {
      enable        = true;
      loopback-hack = false; # I'll update the readme later on this. You probably don't need it.
    };

    virtualisation = {
      enable = true; # enable / disable virt-manager.
      allowed-users = [ "alexpado" ];
    };
  };
  
```

**If you enable yubikey support:** After the first build, execute the `enroll-fido-key` command **as your user** (no sudo, no root) to add your Yubikey to the system.
