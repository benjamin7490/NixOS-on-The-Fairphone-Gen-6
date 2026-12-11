# Mobile NixOS Stage-1 Task — Étape A : Démarrage volatil en RAM + Montage racine USB NBD
# 1. Verrouille immédiatement TOUS les disques UFS internes (/dev/sd*) en lecture seule (blockdev --setro).
# 2. Attend l'initialisation du réseau USB Gadget (172.16.42.1 <-> Hôte PC 172.16.42.2).
# 3. Connecte /dev/nbd0 au serveur NBD du PC hôte afin d'exposer /dev/disk/by-label/NIXOS_ROOT.

class Tasks::Fp6NbdRoot < SingletonTask
  def initialize()
    add_dependency(:Task, Tasks::UDev.instance)
    add_dependency(:Target, :Networking)
    Targets[:SwitchRoot].add_dependency(:Task, self)
  end

  def lock_all_internal_ufs_readonly()
    Dir.glob("/sys/block/sd*").sort.each do |sys_path|
      dev_name = File.basename(sys_path)
      dev_node = File.join("/dev", dev_name)
      next unless File.exist?(dev_node)

      log("[ANTI-BRICK RAM-MODE] Locking internal UFS disk read-only: #{dev_node}")
      begin
        System.run("blockdev", "--setro", dev_node)
      rescue => e
        log("Warning locking #{dev_node}: #{e}")
      end

      Dir.glob("#{dev_node}[0-9]*").sort.each do |part_node|
        begin
          System.run("blockdev", "--setro", part_node)
        rescue => _
        end
      end
    end
  end

  def run()
    lock_all_internal_ufs_readonly()

    host_ip = Configuration["boot"]["nbd"]["hostIP"] rescue "172.16.42.2"
    port = (Configuration["boot"]["nbd"]["port"] rescue 10809).to_s
    export_name = Configuration["boot"]["nbd"]["exportName"] rescue "nixos"

    log("Waiting for host PC NBD server at #{host_ip}:#{port} (export '#{export_name}')...")
    Progress.update({ label: "USB NBD: attente de #{host_ip}:#{port}..." }) if defined?(Progress)

    connected = false
    120.times do |attempt|
      begin
        System.run("ping", "-c", "1", "-W", "1", host_ip)
        System.run("nbd-client", "-N", export_name, "-b", "4096", "-persist", host_ip, port, "/dev/nbd0")
        connected = true
        break
      rescue => e
        log("NBD connection attempt #{attempt + 1}/120 waiting: #{e}")
        sleep(1)
      end
    end

    unless connected
      System.failure(
        "NBD_ROOT_UNREACHABLE",
        "Serveur NBD USB introuvable",
        "Impossible de joindre #{host_ip}:#{port} via USB.\nLancez ./scripts/01-serve-ram-nbd.sh sur le PC.",
        color: "AA0000"
      )
      return
    end

    log("NBD attached on /dev/nbd0; triggering udev for /dev/disk/by-label/NIXOS_ROOT...")
    System.run("udevadm", "trigger", "--action=change", "/sys/block/nbd0") rescue nil
    System.run("udevadm", "settle", "--timeout=10") rescue nil
    Progress.update({ label: "Rootfs NBD connecté, démarrage NixOS..." }) if defined?(Progress)
  end
end
