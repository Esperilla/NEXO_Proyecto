# -*- mode: ruby -*-
# Aprovisionamiento del laboratorio on-premise (VMware Workstation + Vagrant).
# Las VM, sus IP y sus recursos se leen de ansible/inventory/hosts.yml (fuente única de verdad).
# No ejecutes "vagrant up" directamente: usa el punto de entrada .\nexo.ps1, que prepara
# secretos y variables de entorno antes.
require 'yaml'
require 'fileutils'

RAIZ    = File.dirname(File.expand_path(__FILE__))
INV     = YAML.load_file(File.join(RAIZ, 'ansible', 'inventory', 'hosts.yml'))
GRUPOS  = INV['all']['children']
LINUX   = GRUPOS['linux']['hosts']
WINDOWS = GRUPOS['windows']['hosts']

# Máscara del segmento del laboratorio 10.10.0.0/18
MASCARA = '255.255.192.0'

BOX_LINUX       = 'bento/debian-13'
BOX_LINUX_VER   = '202510.26.0'
BOX_WINDOWS     = 'gusztavvargadr/windows-server-2025-standard'
BOX_WINDOWS_VER = '2607.0.0'

# Orden de creación: los servicios base primero; el controlador Ansible (hua-mon01) al final,
# para que cuando Ansible y Zabbix se ejecuten todos los nodos ya existan.
DIR_DISCOS   = File.join(ENV['NEXO_VM_DIR'] || 'D:/nexo-vms', 'discos').tr('\\', '/')
VDISKMANAGER = 'C:/Program Files/VMware/VMware Workstation/vmware-vdiskmanager.exe'

ORDEN       = %w[xal-dc01 coa-srv01 cor-win01 hua-mon01]
CONTROLADOR = 'hua-mon01'

LLAVE_PUB = File.join(RAIZ, '.secrets', 'lab_ed25519.pub')
PUBKEY    = File.exist?(LLAVE_PUB) ? File.read(LLAVE_PUB).strip : nil
if PUBKEY.nil? && (ARGV & %w[up provision reload]).any?
  abort "Falta .secrets/lab_ed25519.pub. Usa el punto de entrada: .\\nexo.ps1 up"
end

Vagrant.configure('2') do |config|
  config.vm.boot_timeout = 900
  config.vm.synced_folder '.', '/vagrant', disabled: true

  ORDEN.each do |nombre|
    es_windows = WINDOWS.key?(nombre)
    h = es_windows ? WINDOWS[nombre] : LINUX[nombre]

    config.vm.define nombre do |m|
      m.vm.box         = es_windows ? BOX_WINDOWS : BOX_LINUX
      m.vm.box_version = es_windows ? BOX_WINDOWS_VER : BOX_LINUX_VER
      # auto_config: false -> Vagrant no reconfigura la red en cada arranque. Si lo hace, en Debian
      # reinicia la red, corta el SSH y aborta antes de montar /vagrant. La IP fija la ponen los
      # aprovisionadores idempotentes 'red-linux' y 'red-windows'.
      m.vm.network 'private_network', ip: h['ansible_host'], netmask: MASCARA, auto_config: false

      m.vm.provider 'vmware_desktop' do |v|
        v.gui             = false
        v.ssh_info_public = true   # SSH directo a la IP de la VM (evita el fallo del NAT de VMware)
        v.vmx['displayName'] = "nexo-#{nombre}"
        v.vmx['memsize']     = h['vm_memory'].to_s
        v.vmx['numvcpus']    = h['vm_cpus'].to_s
      end

      if es_windows
        m.vm.guest        = :windows
        m.vm.communicator = 'winrm'
        # Sin m.vm.hostname: Vagrant reinicia Windows para cambiar el nombre y, con VMware 26H1,
        # se queda en "Waiting for machine to reboot" (no detecta el regreso). El nombre lo pone
        # Ansible (win_hostname + win_reboot), que sí espera el reinicio de forma confiable.
        # Vagrant no aplica la IP fija en Windows con el proveedor VMware (queda en 169.254.x.x).
        # Este aprovisionador idempotente la configura en la tarjeta que NO es la NAT.
        m.vm.provision 'red-windows', type: 'shell', privileged: true, inline: <<~PS
          $ip = '#{h['ansible_host']}'
          $nat = (Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Sort-Object RouteMetric | Select-Object -First 1).InterfaceIndex
          $if = Get-NetAdapter | Where-Object { $_.ifIndex -ne $nat -and $_.Status -eq 'Up' } | Select-Object -First 1
          if (-not (Get-NetIPAddress -IPAddress $ip -ErrorAction SilentlyContinue)) {
            Set-NetIPInterface -InterfaceIndex $if.ifIndex -Dhcp Disabled
            Get-NetIPAddress -InterfaceIndex $if.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Remove-NetIPAddress -Confirm:$false
            New-NetIPAddress -InterfaceIndex $if.ifIndex -IPAddress $ip -PrefixLength 18 | Out-Null
            Write-Output "IP $ip configurada en $($if.Name)"
          }
          Get-NetConnectionProfile | Where-Object NetworkCategory -ne 'Private' | Set-NetConnectionProfile -NetworkCategory Private
          if (-not (Get-NetFirewallRule -DisplayName 'NEXO WinRM laboratorio' -ErrorAction SilentlyContinue)) {
            New-NetFirewallRule -DisplayName 'NEXO WinRM laboratorio' -Direction Inbound -Protocol TCP -LocalPort 5985 -RemoteAddress '#{INV['all']['vars']['lab_red']}' -Action Allow | Out-Null
          }
        PS
      else
        # IP fija del laboratorio en la tarjeta que NO es la NAT (idempotente: solo si falta)
        m.vm.provision 'red-linux', type: 'shell', inline: <<~SH
          ip=#{h['ansible_host']}
          if ! ip -4 addr | grep -q " $ip/"; then
            nat=$(ip route show default | awk '{print $5; exit}')
            ifc=$(ls /sys/class/net | grep -vE "^(lo|$nat|docker|br-|veth|wg)" | head -1)
            printf 'auto %s\\niface %s inet static\\n  address %s/#{INV['all']['vars']['lab_prefijo']}\\n' "$ifc" "$ifc" "$ip" > /etc/network/interfaces.d/nexo-lab
            ifup "$ifc" || ip addr add "$ip/#{INV['all']['vars']['lab_prefijo']}" dev "$ifc"
            ip link set "$ifc" up
            echo "IP $ip configurada en $ifc"
          fi
        SH

        # Llave del laboratorio para que el controlador Ansible entre por SSH (idempotente)
        m.vm.provision 'llave-lab', type: 'shell', inline: <<~SH
          install -d -m700 -o vagrant -g vagrant /home/vagrant/.ssh
          touch /home/vagrant/.ssh/authorized_keys
          grep -qxF '#{PUBKEY}' /home/vagrant/.ssh/authorized_keys || echo '#{PUBKEY}' >> /home/vagrant/.ssh/authorized_keys
          chown vagrant:vagrant /home/vagrant/.ssh/authorized_keys; chmod 600 /home/vagrant/.ssh/authorized_keys
        SH

        # Discos virtuales extra para el RAID por software (solo Coatepec).
        # No se usa config.vm.disk: en vagrant-vmware-desktop 3.0.5 falla (disk.rb:129, filename nil).
        # Se crean con vmware-vdiskmanager antes de "up" y se conectan al controlador SATA (puertos 2..n).
        discos = (1..(h['vm_discos_raid'] || 0)).map { |i| File.join(DIR_DISCOS, "#{nombre}-raid#{i}.vmdk") }
        unless discos.empty?
          m.vm.provider 'vmware_desktop' do |v|
            discos.each_with_index do |d, i|
              v.vmx["sata0:#{i + 2}.present"]  = 'TRUE'
              v.vmx["sata0:#{i + 2}.filename"] = d
            end
          end
          m.trigger.before :up do |t|
            t.name = 'Crear discos del RAID'
            t.ruby do |_env, _machine|
              FileUtils.mkdir_p(DIR_DISCOS)
              discos.each do |d|
                next if File.exist?(d)
                system(VDISKMANAGER, '-c', '-s', h['vm_disco_raid_tam'], '-a', 'lsilogic', '-t', '0', d) ||
                  abort("No se pudo crear #{d}")
              end
            end
          end
          m.trigger.after :destroy do |t|
            t.name = 'Borrar discos del RAID'
            t.ruby { |_env, _machine| discos.each { |d| Dir.glob(d.sub(/\.vmdk\z/, '*.vmdk')).each { |f| File.delete(f) } } }
          end
        end
      end

      if nombre == CONTROLADOR
        m.vm.synced_folder '.', '/vagrant'
        m.vm.provision 'controlador', type: 'shell', path: 'scripts/controlador.sh'
        m.vm.provision 'ansible', type: 'shell', privileged: false,
                       inline: 'bash /vagrant/scripts/ejecutar-ansible.sh site.yml'
      end
    end
  end
end
