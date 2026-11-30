# Windows 11 test VM under libvirt, defined declaratively.
#
# What Nix manages: libvirtd/swtpm, the domain XML (q35, UEFI Secure Boot
# with the Microsoft keys, TPM 2.0, virtio disk/net, Hyper-V enlightenments),
# the NAT network, the qcow2 disk, and a small setup ISO (autounattend.xml,
# virtio drivers + guest tools, first-logon cleanup script).
# What it does not: anything inside Windows after the first logon. Apps
# (WireGuard, Office, ...) are installed by hand, same as on the real PCs.
#
# First install:
#   1. put a Windows 11 ISO at `install.iso` (default below), rebuild
#   2. `win11-install` (starts the VM, presses the "boot from CD" key, opens a viewer)
#   3. wait: setup, OOBE and the first-logon script run unattended and end in a reboot
#   4. set `install.enable = false`, rebuild (detaches both ISOs)
#
# Reinstall from scratch: `virsh undefine --nvram --tpm win11`,
# `rm /var/lib/libvirt/images/win11.qcow2`, set `install.enable = true`, rebuild.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.virtualisation.win11-vm;
  inherit (lib) mkOption types;

  virsh = "${config.virtualisation.libvirtd.package}/bin/virsh -c qemu:///system";
  imagesDir = "/var/lib/libvirt/images";
  diskPath = "${imagesDir}/${cfg.name}.qcow2";
  nvramPath = "/var/lib/libvirt/qemu/nvram/${cfg.name}_VARS.fd";

  # Fixed UUID so `virsh define` on rebuild updates the domain instead of
  # failing with "already exists with uuid ...".
  uuid =
    let
      h = builtins.hashString "sha256" "win11-vm:${cfg.name}";
      s = lib.substring;
    in
    "${s 0 8 h}-${s 8 4 h}-4${s 13 3 h}-8${s 17 3 h}-${s 20 12 h}";

  ovmf = pkgs.OVMFFull; # secure boot + SMM build, ships the MS-keys vars template

  unattend = pkgs.writeText "autounattend.xml" (import ./autounattend.nix { inherit lib cfg; });

  debloatList = pkgs.writeText "debloat.txt" (lib.concatLines cfg.debloat.appx);

  setupIso =
    pkgs.runCommand "${cfg.name}-setup.iso" { nativeBuildInputs = [ pkgs.xorriso ]; }
      ''
        mkdir -p root/drivers root/setup
        cp ${unattend} root/autounattend.xml
        cp ${./firstlogon.ps1} root/setup/firstlogon.ps1
        cp ${debloatList} root/setup/debloat.txt

        tools=${pkgs.virtio-win}/virtio-win-guest-tools.exe
        test -e "$tools" || { echo "virtio-win-guest-tools.exe missing from virtio-win" >&2; exit 1; }
        cp "$tools" root/setup/

        # Only the amd64 Windows 11 (or 10, if there's no 11 build) drivers,
        # setup searches root/drivers recursively.
        for d in ${pkgs.virtio-win}/*/; do
          n=$(basename "$d")
          for v in w11 w10; do
            if [ -d "$d/$v/amd64" ]; then cp -r "$d/$v/amd64" "root/drivers/$n"; break; fi
          done
        done
        test -d root/drivers/viostor || { echo "viostor driver not found in virtio-win" >&2; exit 1; }

        xorriso -as mkisofs -quiet -J -joliet-long -R -V WIN11SETUP -o $out root
      '';

  installerDisks = lib.optionalString cfg.install.enable ''
    <disk type='file' device='cdrom'>
      <driver name='qemu' type='raw'/>
      <source file='${cfg.install.iso}'/>
      <target dev='sda' bus='sata'/>
      <readonly/>
      <boot order='2'/>
    </disk>
    <disk type='file' device='cdrom'>
      <driver name='qemu' type='raw'/>
      <source file='${setupIso}'>
        <seclabel model='dac' relabel='no'/>
      </source>
      <target dev='sdb' bus='sata'/>
      <readonly/>
    </disk>
  '';

  domainXml = pkgs.writeText "${cfg.name}.xml" ''
    <domain type='kvm'>
      <name>${cfg.name}</name>
      <uuid>${uuid}</uuid>
      <description>Managed by NixOS (virtualisation.win11-vm), changes made here are overwritten on rebuild.</description>
      <memory unit='MiB'>${toString cfg.memory}</memory>
      <currentMemory unit='MiB'>${toString cfg.memory}</currentMemory>
      <vcpu placement='static'>${toString cfg.vcpus}</vcpu>
      <iothreads>1</iothreads>
      <os>
        <type arch='x86_64' machine='q35'>hvm</type>
        <loader readonly='yes' secure='yes' type='pflash'>${ovmf.firmware}</loader>
        <nvram template='${ovmf.variablesMs}'>${nvramPath}</nvram>
      </os>
      <features>
        <acpi/>
        <apic/>
        <hyperv mode='custom'>
          <relaxed state='on'/>
          <vapic state='on'/>
          <spinlocks state='on' retries='8191'/>
          <vpindex state='on'/>
          <runtime state='on'/>
          <synic state='on'/>
          <stimer state='on'>
            <direct state='on'/>
          </stimer>
          <reset state='on'/>
          <frequencies state='on'/>
          <tlbflush state='on'/>
          <ipi state='on'/>
        </hyperv>
        <vmport state='off'/>
        <smm state='on'/>
      </features>
      <cpu mode='host-passthrough' check='none' migratable='on'>
        <topology sockets='1' dies='1' cores='${toString cfg.vcpus}' threads='1'/>
        <!-- no nested virt: otherwise Windows turns on VBS/HVCI, which costs a lot of speed in a VM -->
        <feature policy='disable' name='svm'/>
      </cpu>
      <clock offset='localtime'>
        <timer name='rtc' tickpolicy='catchup'/>
        <timer name='pit' tickpolicy='delay'/>
        <timer name='hpet' present='no'/>
        <timer name='hypervclock' present='yes'/>
      </clock>
      <on_poweroff>destroy</on_poweroff>
      <on_reboot>restart</on_reboot>
      <on_crash>destroy</on_crash>
      <pm>
        <suspend-to-mem enabled='no'/>
        <suspend-to-disk enabled='no'/>
      </pm>
      <devices>
        <emulator>/run/libvirt/nix-emulators/qemu-system-x86_64</emulator>
        <disk type='file' device='disk'>
          <driver name='qemu' type='qcow2' cache='none' io='native' discard='unmap' detect_zeroes='unmap' iothread='1'/>
          <source file='${diskPath}'/>
          <target dev='vda' bus='virtio'/>
          <boot order='1'/>
        </disk>
        ${installerDisks}
        <controller type='usb' model='qemu-xhci' ports='15'/>
        <interface type='network'>
          <source network='default'/>
          <model type='virtio'/>
        </interface>
        <input type='tablet' bus='usb'/>
        <tpm model='tpm-crb'>
          <backend type='emulator' version='2.0'/>
        </tpm>
        <graphics type='spice' autoport='yes'>
          <listen type='address' address='127.0.0.1'/>
          <image compression='off'/>
        </graphics>
        <video>
          <model type='qxl' ram='65536' vram='65536' vgamem='16384' heads='1' primary='yes'/>
        </video>
        <sound model='ich9'>
          <audio id='1'/>
        </sound>
        <audio id='1' type='spice'/>
        <channel type='spicevmc'>
          <target type='virtio' name='com.redhat.spice.0'/>
        </channel>
        <channel type='unix'>
          <target type='virtio' name='org.qemu.guest_agent.0'/>
        </channel>
        <redirdev bus='usb' type='spicevmc'/>
        <redirdev bus='usb' type='spicevmc'/>
        <memballoon model='virtio'/>
        <rng model='virtio'>
          <backend model='random'>/dev/urandom</backend>
        </rng>
      </devices>
    </domain>
  '';

  # libvirt's stock NAT network; the NixOS module doesn't create it.
  networkXml = pkgs.writeText "libvirt-default-network.xml" ''
    <network>
      <name>default</name>
      <forward mode='nat'/>
      <bridge name='virbr0' stp='on' delay='0'/>
      <ip address='192.168.122.1' netmask='255.255.255.0'>
        <dhcp>
          <range start='192.168.122.2' end='192.168.122.254'/>
        </dhcp>
      </ip>
    </network>
  '';

  # The Windows ISO's EFI loader waits for "press any key to boot from CD",
  # so keep pressing Enter for a few seconds after starting.
  installScript = pkgs.writeShellScriptBin "${cfg.name}-install" ''
    set -eu
    ${virsh} start ${cfg.name}
    for _ in $(seq 1 30); do
      ${virsh} send-key ${cfg.name} KEY_ENTER >/dev/null 2>&1 || true
      sleep 0.5
    done
    exec ${pkgs.virt-viewer}/bin/virt-viewer -c qemu:///system --attach ${cfg.name}
  '';
in
{
  options.virtualisation.win11-vm = {
    enable = lib.mkEnableOption "the declarative Windows 11 libvirt VM";

    name = mkOption {
      type = types.str;
      default = "win11";
      description = "libvirt domain name; also the disk file name and computer name.";
    };

    memory = mkOption {
      type = types.ints.positive;
      default = 6144;
      description = "RAM in MiB.";
    };

    vcpus = mkOption {
      type = types.ints.positive;
      default = 4;
      description = "Virtual CPU cores.";
    };

    diskSize = mkOption {
      type = types.ints.positive;
      default = 64;
      description = ''
        Virtual disk size in GiB (thin qcow2, only used space takes room on
        the host). Windows 11 setup refuses disks below 64 GB.
        Only used when the disk is created.
      '';
    };

    install = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Attach the Windows ISO and the generated setup ISO. Turn off after installing.";
      };

      iso = mkOption {
        type = types.str;
        default = "${imagesDir}/Win11_x64.iso";
        description = "Path on the host to the Windows 11 ISO (a string, so it isn't copied to the store).";
      };

      edition = mkOption {
        type = types.str;
        default = "Windows 11 Pro";
        description = "Image name in install.wim/esd to install.";
      };

      productKey = mkOption {
        type = types.nullOr types.str;
        # Microsoft's generic install key for Pro: selects the edition, doesn't activate.
        default = "VK7JG-NPHTM-C97JM-9MPGT-3V66T";
        description = "Key used during setup; null to skip (e.g. for an evaluation/LTSC ISO).";
      };
    };

    user = {
      name = mkOption {
        type = types.str;
        default = "tester";
        description = "Local administrator account, logged in automatically.";
      };
      password = mkOption {
        type = types.str;
        default = "tester";
        description = "Its password. Ends up readable in the Nix store, test VM only.";
      };
    };

    locale = {
      ui = mkOption {
        type = types.str;
        default = "en-US";
        description = "Display language; has to be a language the ISO contains.";
      };
      input = mkOption {
        type = types.str;
        default = "0409:00020409"; # US-International, closest to altgr-intl
        description = "Keyboard layout (language:layout id).";
      };
      user = mkOption {
        type = types.str;
        default = "de-DE";
        description = "Formats for dates, numbers, currency.";
      };
      timeZone = mkOption {
        type = types.str;
        default = "W. Europe Standard Time";
      };
    };

    debloat.appx = mkOption {
      type = types.listOf types.str;
      description = "Appx packages removed at the first logon (provisioned and installed).";
      default = [
        "Clipchamp.Clipchamp"
        "Microsoft.549981C3F5F10" # Cortana
        "Microsoft.BingNews"
        "Microsoft.BingSearch"
        "Microsoft.BingWeather"
        "Microsoft.Copilot"
        "Microsoft.GamingApp"
        "Microsoft.GetHelp"
        "Microsoft.Getstarted"
        "Microsoft.MicrosoftOfficeHub"
        "Microsoft.MicrosoftSolitaireCollection"
        "Microsoft.MicrosoftStickyNotes"
        "Microsoft.OutlookForWindows"
        "Microsoft.People"
        "Microsoft.PowerAutomateDesktop"
        "Microsoft.Todos"
        "Microsoft.Windows.DevHome"
        "Microsoft.WindowsAlarms"
        "Microsoft.WindowsCommunicationsApps"
        "Microsoft.WindowsFeedbackHub"
        "Microsoft.WindowsMaps"
        "Microsoft.WindowsSoundRecorder"
        "Microsoft.Xbox.TCUI"
        "Microsoft.XboxGameOverlay"
        "Microsoft.XboxGamingOverlay"
        "Microsoft.XboxIdentityProvider"
        "Microsoft.XboxSpeechToTextOverlay"
        "Microsoft.YourPhone"
        "Microsoft.ZuneMusic"
        "Microsoft.ZuneVideo"
        "MicrosoftCorporationII.QuickAssist"
        "MicrosoftTeams"
        "MSTeams"
      ];
    };
  };

  config = lib.mkIf cfg.enable {
    virtualisation.libvirtd = {
      enable = true;
      qemu.swtpm.enable = true;
    };
    virtualisation.spiceUSBRedirection.enable = true;
    programs.virt-manager.enable = true;
    environment.systemPackages = [
      pkgs.virt-viewer
      installScript
    ];

    # DHCP and DNS from libvirt's dnsmasq on the NAT bridge
    networking.firewall.interfaces.virbr0 = {
      allowedUDPPorts = [
        53
        67
      ];
      allowedTCPPorts = [ 53 ];
    };

    systemd.services."libvirt-${cfg.name}" = {
      description = "Define the ${cfg.name} libvirt VM";
      after = [ "libvirtd.service" ];
      requires = [ "libvirtd.service" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        set -eu
        mkdir -p ${imagesDir}
        if [ ! -e ${diskPath} ]; then
          ${config.virtualisation.libvirtd.qemu.package}/bin/qemu-img create -f qcow2 \
            -o cluster_size=64k,lazy_refcounts=on ${diskPath} ${toString cfg.diskSize}G
        fi

        if ! ${virsh} net-info default >/dev/null 2>&1; then
          ${virsh} net-define ${networkXml}
        fi
        ${virsh} net-autostart default
        if ! ${virsh} net-info default | grep -q '^Active:.*yes'; then
          ${virsh} net-start default
        fi

        ${lib.optionalString cfg.install.enable ''
          if [ ! -e ${lib.escapeShellArg cfg.install.iso} ]; then
            echo "warning: Windows ISO ${cfg.install.iso} not found, ${cfg.name} won't start until it's there" >&2
          fi
        ''}
        # Updates the persistent config; a running VM picks it up at its next cold boot.
        ${virsh} define ${domainXml}
      '';
    };
  };
}
