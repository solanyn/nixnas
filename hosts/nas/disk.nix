# nixnas boot disk layout (disko) — spare 3 TB Hitachi HDD (sdc).
# world (sda) is untouched; only this disk is partitioned/formatted.
{ ... }: {
  disko.devices.disk.boot = {
    type = "disk";
    device = "/dev/disk/by-id/ata-Hitachi_HDS5C3030BLE630_MCE9215Q0AM6ZW";
    content = {
      type = "gpt";
      partitions = {
        ESP = {
          priority = 1;
          name = "ESP";
          type = "EF00";
          size = "1G";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            mountOptions = [ "umask=0077" ];
          };
        };
        root = {
          priority = 2;
          name = "root";
          size = "100%";
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/";
          };
        };
      };
    };
  };
}
