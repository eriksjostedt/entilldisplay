#!/usr/bin/env bash
# Roll: skrivarserver (CUPS) — valfri roll för EN skärm-burk på plats.
# Körs av bootstrap.sh när rollen är vald (flagga på boot-partitionen eller --roll skrivare),
# eller för hand:  sudo bash roller/skrivare.sh [--ip 192.168.32.99]
# Idempotent.
#
# Varför på en skärm och inte på .52: skrivaren står i krogens nät och saknar egen
# AirPrint/IPP (HP LaserJet P2055dn, bara port 9100/515). CUPS på plats gör den till
# en AirPrint-skrivare för alla i krogens nät — och fungerar även när förbindelsen
# hem ligger nere (enheter på plats ska klara sig själva).
#
# Säkerhet:
#   - cups-browsed installeras ALDRIG (fjärrsårbarhet 2024, CVE-2024-47176 m.fl.)
#   - utskrift: bara från lokalt nät (@LOCAL) + tailnet (100.64.0.0/10)
#   - administration: bara localhost + tailnet
set -euo pipefail

SKRIVARE_IP="192.168.32.99"
KO="Krogskrivaren"
while [ $# -gt 0 ]; do
  case "$1" in
    --ip) SKRIVARE_IP="$2"; shift 2;;
    --ko) KO="$2"; shift 2;;
    *) echo "okänt argument: $1" >&2; exit 1;;
  esac
done
# Boot-partitionen kan skriva över IP:t (redigerbar från valfri dator).
for f in /boot/firmware/entilldisplay-skrivare /boot/entilldisplay-skrivare; do
  [ -s "$f" ] && SKRIVARE_IP="$(tr -d ' \r\n' < "$f")" && break
done
[ "$(id -u)" = 0 ] || { echo "FEL: kör med sudo" >&2; exit 1; }

echo "==> skrivarroll: CUPS → $KO (socket://$SKRIVARE_IP:9100)"
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y --no-install-recommends cups cups-filters printer-driver-hpcups avahi-daemon

# cups-browsed får aldrig finnas här.
if dpkg -s cups-browsed >/dev/null 2>&1; then apt-get purge -y cups-browsed; fi
systemctl mask cups-browsed.service >/dev/null 2>&1 || true

cat > /etc/cups/cupsd.conf <<'CONF'
# Hanteras av entilldisplay/roller/skrivare.sh — ändringar här skrivs över.
LogLevel warn
# Nås även via tailnet-namnet (krog-vagg1.<tailnet>.ts.net) — annars svarar CUPS 400.
ServerAlias *
MaxLogSize 1m
Listen 0.0.0.0:631
Listen /run/cups/cups.sock
Browsing Yes
BrowseLocalProtocols dnssd
DefaultAuthType Basic
WebInterface Yes
DefaultShared Yes
<Location />
  Order allow,deny
  Allow localhost
  Allow @LOCAL
  Allow 100.64.0.0/10
</Location>
<Location /admin>
  Order allow,deny
  Allow localhost
  Allow 100.64.0.0/10
</Location>
<Location /admin/conf>
  AuthType Default
  Require user @SYSTEM
  Order allow,deny
  Allow localhost
  Allow 100.64.0.0/10
</Location>
<Policy default>
  JobPrivateAccess default
  JobPrivateValues default
  SubscriptionPrivateAccess default
  SubscriptionPrivateValues default
  <Limit Create-Job Print-Job Print-URI Validate-Job>
    Order deny,allow
  </Limit>
  <Limit Send-Document Send-URI Hold-Job Release-Job Restart-Job Purge-Jobs Set-Job-Attributes Create-Job-Subscription Renew-Subscription Cancel-Subscription Get-Notifications Reprocess-Job Cancel-Current-Job Suspend-Current-Job Resume-Job Cancel-My-Jobs Close-Job CUPS-Move-Job CUPS-Get-Document>
    Require user @OWNER @SYSTEM
    Order deny,allow
  </Limit>
  <Limit CUPS-Add-Modify-Printer CUPS-Delete-Printer CUPS-Add-Modify-Class CUPS-Delete-Class CUPS-Set-Default CUPS-Get-Devices>
    AuthType Default
    Require user @SYSTEM
    Order deny,allow
  </Limit>
  <Limit Pause-Printer Resume-Printer Enable-Printer Disable-Printer Pause-Printer-After-Current-Job Hold-New-Jobs Release-Held-New-Jobs Deactivate-Printer Activate-Printer Restart-Printer Shutdown-Printer Startup-Printer Promote-Job Schedule-Job-After Cancel-Jobs CUPS-Accept-Jobs CUPS-Reject-Jobs>
    AuthType Default
    Require user @SYSTEM
    Order deny,allow
  </Limit>
  <Limit Cancel-Job CUPS-Authenticate-Job>
    Require user @OWNER @SYSTEM
    Order deny,allow
  </Limit>
  <Limit All>
    Order deny,allow
  </Limit>
</Policy>
CONF
usermod -aG lpadmin eriks 2>/dev/null || true
systemctl enable --now avahi-daemon cups >/dev/null
systemctl restart cups

# Drivrutin: HPs egen för P2055dn om den finns, annars generisk PCL.
MODELL="$(lpinfo -m 2>/dev/null | awk '/hpcups/ && tolower($0) ~ /p2055/ {print $1; exit}')"
[ -n "$MODELL" ] || MODELL="$(lpinfo -m 2>/dev/null | awk 'tolower($0) ~ /generic pcl 6|pxlcolor|pxlmono/ {print $1; exit}')"
echo "   drivrutin: ${MODELL:-saknas}"
lpadmin -p "$KO" -E -v "socket://$SKRIVARE_IP:9100" -m "$MODELL" \
  -D "HP LaserJet P2055dn (krogen)" -L "Sundbro Krog" \
  -o printer-is-shared=true -o media-default=iso_a4_210x297mm -o PageSize=A4 -o Duplex=None
lpadmin -d "$KO"
cupsenable "$KO"; cupsaccept "$KO"

echo "==> klart: $(lpstat -p "$KO" 2>/dev/null | head -1)"
echo "   fjärrutskrift (tailnet): ipp://$(hostname).tailf0de83.ts.net:631/printers/$KO"
