# nixnas boot disk layout (disko) — 447 GB Crucial SSD (sdb), replacing TrueNAS.
# world (sda) is untouched; only this SSD is partitioned/formatted.
{ ... }: {
  disko.devices.disk.boot = {
    type = "disk";
    device = "/dev/disk/by-id/ata-CT480BX500SSD1_1906E172F4F1";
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
