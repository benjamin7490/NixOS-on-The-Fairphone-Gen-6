# Mobile NixOS Stage-1 Task — Étape B : Dual-Boot Slot B (super -> /dev/mapper/system_b)
# 1. Analyse les métadonnées LP de /dev/disk/by-partlabel/super (slot 1 puis fallback slot 0).
# 2. Crée les périphériques dm-linear (/dev/mapper/system_b, etc.).
# 3. Verrouille immédiatement en lecture seule (blockdev --setro) toutes les partitions *_a,
#    userdata, persist, metadata et tous les LUNs bootloader UFS avant tout montage.
# 4. Vérifie et redimensionne automatiquement le système de fichiers ext4 de system_b.

class Tasks::Fp6DynamicPartitions < SingletonTask
  SUPER_DEV = "/dev/disk/by-partlabel/super"
  TARGET_MAPPER = "/dev/mapper/system_b"

  def initialize()
    add_dependency(:Task, Tasks::UDev.instance)
    add_dependency(:Devices, SUPER_DEV)
    Targets[:SwitchRoot].add_dependency(:Task, self)
  end

  def valid_system_b?()
    return false unless File.exist?(TARGET_MAPPER)
    begin
      out = `blockdev --getsize64 #{TARGET_MAPPER} 2>/dev/null`.strip
      out.to_i > (64 * 1024 * 1024)
    rescue => _
      false
    end
  end

  def map_super_slot(slot_num)
    log("Attempting make-dynpart-mappings on #{SUPER_DEV} (metadata slot #{slot_num})...")
    begin
      System.run("make-dynpart-mappings", SUPER_DEV, slot_num.to_s)
      System.run("dmsetup", "mknodes") rescue nil
      System.run("udevadm", "trigger", "--action=add") rescue nil
      System.run("udevadm", "settle", "--timeout=5") rescue nil
    rescue => e
      log("make-dynpart-mappings slot #{slot_num} returned: #{e}")
    end
    valid_system_b?()
  end

  def enforce_antibrick_readonly()
    # 1. Lock all Slot A logical partitions in /dev/mapper/*_a
    Dir.glob("/dev/mapper/*_a").sort.each do |node|
      log("[ANTI-BRICK SLOT-B] Locking Slot A logical partition RO: #{node}")
      System.run("blockdev", "--setro", node) rescue nil
    end

    # 2. Lock critical Android physical partitions by partlabel
    ["userdata", "persist", "metadata", "boot_a", "init_boot_a", "vendor_boot_a", "dtbo_a", "vbmeta_a", "vbmeta_system_a",
     "xbl_a", "xbl_b", "xbl_config_a", "xbl_config_b", "abl_a", "abl_b", "tz_a", "tz_b", "hyp_a", "hyp_b", "devcfg_a", "devcfg_b", "aop_a", "aop_b"].each do |label|
      path = File.join("/dev/disk/by-partlabel", label)
      if File.exist?(path)
        System.run("blockdev", "--setro", path) rescue nil
      end
    end

    # 3. Lock whole-disk UFS LUNs that hold bootloaders/GPTs (skip only super LUN and modemst NV LUN)
    super_real = File.realpath(SUPER_DEV) rescue ""
    super_disk = super_real.sub(/[0-9]+$/, "")
    modem_real = File.realpath("/dev/disk/by-partlabel/modemst1") rescue ""
    modem_disk = modem_real.sub(/[0-9]+$/, "")

    Dir.glob("/sys/block/sd*").sort.each do |sys_path|
      disk = File.join("/dev", File.basename(sys_path))
      next if disk == super_disk || disk == modem_disk
      log("[ANTI-BRICK SLOT-B] Locking UFS bootloader/GPT LUN RO: #{disk}")
      System.run("blockdev", "--setro", disk) rescue nil
    end
  end

  def run()
    Progress.update({ label: "Mapping super -> system_b..." }) if defined?(Progress)

    unless map_super_slot(1)
      log("system_b not populated in metadata slot 1; falling back to metadata slot 0...")
      System.run("dmsetup", "remove_all") rescue nil
      unless map_super_slot(0)
        System.failure(
          "DYNPART_SYSTEM_B_NOT_FOUND",
          "Partition logique system_b introuvable",
          "Impossible de trouver system_b dans super.\nVérifiez le flash via fastbootd.",
          color: "AA0000"
        )
        return
      end
    end

    enforce_antibrick_readonly()

    log("Checking and expanding ext4 filesystem on #{TARGET_MAPPER}...")
    System.run("e2fsck", "-pf", TARGET_MAPPER) rescue nil
    System.run("resize2fs", TARGET_MAPPER) rescue nil
    System.run("udevadm", "settle", "--timeout=5") rescue nil
  end
end
