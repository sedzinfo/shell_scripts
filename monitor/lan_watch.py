#!/usr/bin/env python3
"""
Warns when a new device joins the local network, on Windows and on Linux. The first time it
trusts every device that is on the network: it looks for them for a minute, shows them and
writes them to a list. From then on it looks every minute. When a device that is not in the
list is there, a warning stays on the screen until you answer it: trust the device, which adds
it to the list, or not, and then you are warned again when it comes back after 10 minutes or
more. Where there is no screen, the warning is only printed and written to the log.

  lan_watch.py                       watches in this window; Ctrl+C to stop
  lan_watch.py --autostart           watches in the background, now and after every login
  lan_watch.py --no-autostart        stops that
  lan_watch.py --every 30            looks every 30 seconds instead of 60
  lan_watch.py --network 192.168.2.0/24   this network instead of the one it finds itself

On Windows, write python and the path of the script: python monitor\\lan_watch.py

The list is trusted.txt, a text file with a line for each device, which you can change: add the
MAC address of a device, and you are not warned about it any more; take a line out, and you are
warned about that device; delete the file, and it trusts what is there then. The warnings are in
log.txt. Both are in %LOCALAPPDATA%\\lan_watch on Windows and in ~/.config/lan_watch on Linux.

A device is known by the MAC address of its network card. To find them, an empty packet goes
to every address of the network, so that the system asks who has it (ARP), and the answers are
in a table of the system. A device that answers no ping answers this too, and it needs no sudo
and no administrator. It needs only Python, 3.8 or later.
"""
import argparse
import ctypes
import http.client
import ipaddress
import os
import re
import select
import shutil
import socket
import struct
import subprocess
import sys
import threading
import time
import traceback
import urllib.request
from pathlib import Path

WINDOWS = os.name == "nt"
FOLDER = Path(os.environ.get("LOCALAPPDATA") or Path.home() / ".config") / "lan_watch"
TRUSTED = FOLDER / "trusted.txt"
LOG = FOLDER / "log.txt"
# the file that tells a lan_watch in the background to stop
STOP = FOLDER / "stop"
# where Windows and the desktops of Linux look for what starts after a login
RUN_KEY = r"Software\Microsoft\Windows\CurrentVersion\Run"
DESKTOP_FILE = Path.home() / ".config" / "autostart" / "lan_watch.desktop"
# the public list of the makers of network cards
MAKERS = "https://standards-oui.ieee.org/oui/oui.csv"
# the seconds that the answers to a scan take: the system asks three times, a second apart
ANSWER_TIME = 4
# the scans of the first time, as a device that saves power can miss one
FIRST_SCANS = 7
# a device that you do not trust is new again after it was away for as many seconds
AWAY = 600
# the devices that a warning on the screen is about now
ASKED = set()
HEADER = """\
# The devices that lan_watch.py trusts: a line for each, its MAC address and then any text.
# Take a line out, and you are warned about that device.
"""


################################################################################
# The network

def run(*command):
    """Returns what a program of the system prints, without a window for it on Windows"""
    flags = {"creationflags": subprocess.CREATE_NO_WINDOW} if WINDOWS else {}
    result = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL, check=False, timeout=30, **flags)
    return result.stdout.decode("ascii", "replace")


def find_network():
    """Returns the network of the adapter that leads to the internet, or None without one. The
    address of a VPN has no network around it, and one larger than a /20 takes too long"""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
        try:
            # sends nothing: it only makes the system choose the adapter
            probe.connect(("192.0.2.1", 9))
        except OSError:
            return None
        own = probe.getsockname()[0]
    # the words that these programs print depend on the language, the numbers do not: the mask
    # is the next address after this machine's own
    if WINDOWS:
        mask = re.search(re.escape(own) + r"\D.*?(\d+\.\d+\.\d+\.\d+)", run("ipconfig"), re.S)
    else:
        mask = re.search(r"\b" + re.escape(own) + r"/(\d+)", run("ip", "-4", "addr"))
    network = ipaddress.ip_network(f"{own}/{mask[1]}", strict=False) if mask else None
    return network if network and 20 <= network.prefixlen <= 30 else None


def read_table():
    """Returns the IP and MAC addresses of the devices that the system knows, in pairs"""
    if WINDOWS:
        rows = re.findall(r"(\d+\.\d+\.\d+\.\d+)\s+((?:[0-9a-f]{2}-){5}[0-9a-f]{2})", run("arp", "-a"))
    else:
        lines = Path("/proc/net/arp").read_text(encoding="ascii").splitlines()[1:]
        # 0x0: asked, but no answer
        rows = [(line.split()[0], line.split()[3]) for line in lines if line.split()[2] != "0x0"]
    return [(ip, mac.replace("-", ":")) for ip, mac in rows]


def scan(network):
    """Returns the devices on the network now: a dictionary of MAC and IP addresses"""
    hosts = [str(host) for host in network.hosts()]
    devices = {}
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sender:
        # in parts, as Windows keeps no more than 256 devices in its table
        for start in range(0, len(hosts), 254):
            for host in hosts[start:start + 254]:
                try:
                    sender.sendto(b"", (host, 9))
                except OSError:
                    pass
            pause(ANSWER_TIME)
            for ip, mac in read_table():
                if ipaddress.ip_address(ip) in network and mac not in ("ff:ff:ff:ff:ff:ff", "00:00:00:00:00:00"):
                    devices.setdefault(mac, set()).add(ip)
    return devices


################################################################################
# What a device is: its maker and its name

def read_makers():
    """Returns the makers of network cards by the first 6 digits of the MAC address"""
    file = FOLDER / "oui.csv"
    if not file.exists() or time.time() - file.stat().st_mtime > 30 * 24 * 3600:
        try:
            request = urllib.request.Request(MAKERS, headers={"User-Agent": "lan_watch.py"})
            with urllib.request.urlopen(request, timeout=30) as answer:
                data = answer.read()
            if data.startswith(b"Registry,"):
                file.write_bytes(data)
        except (OSError, http.client.HTTPException):
            pass
    if not file.exists():
        return {}
    # MA-L,E44E12,"Name, Inc.",address: the name in quotes when it has a comma
    rows = re.findall(r'^MA-L,([0-9A-F]{6}),(?:"([^"]*)"|([^,\n]*))',
                      file.read_text(encoding="utf-8", errors="replace"), re.M)
    return {digits: (quoted or plain).strip() for digits, quoted, plain in rows}


def describe_maker(mac, makers):
    """Returns the maker of a network card, or why it is not known"""
    maker = makers.get(mac.replace(":", "")[:6].upper())
    if maker:
        return clean_text(maker)
    # this bit says that the device made up the address itself
    if int(mac[1], 16) & 2:
        return "private address, as phones use"
    return "unknown maker"


def clean_text(text):
    """Returns a text from outside without line breaks and control characters, and not too long"""
    return "".join(letter for letter in text if letter.isprintable())[:60]


def read_dns_name(packet, at):
    """Returns the name at a place of a DNS packet, and the place after it"""
    labels = []
    after = None
    first = at
    while packet[at]:
        size = packet[at]
        if size < 64:
            labels.append(packet[at + 1:at + 1 + size].decode("utf-8", "replace"))
            at += 1 + size
        else:
            # the rest of the name stands earlier in the packet. Each time earlier than before,
            # or a packet made for it would keep this going for ever
            after = after or at + 2
            at = (size & 63) * 256 + packet[at + 1]
            if at >= first:
                raise ValueError("a name that does not end")
            first = at
    return ".".join(labels), after or at + 1


def read_dns_answers(packet):
    """Returns the names in a DNS answer by what was asked, such as 5.2.168.192.in-addr.arpa"""
    names = {}
    try:
        questions, answers = struct.unpack(">2H", packet[4:8])
        at = 12
        for _ in range(questions):
            at = read_dns_name(packet, at)[1] + 4
        for _ in range(answers):
            asked, at = read_dns_name(packet, at)
            kind, size = struct.unpack(">H6xH", packet[at:at + 10])
            at += 10
            if kind == 12:
                names[asked.lower()] = read_dns_name(packet, at)[0]
            at += size
    except (IndexError, ValueError, struct.error):
        pass
    return names


def find_names(ips):
    """Returns the names of devices by IP address, looked for all at once, for 3 seconds"""
    dns = {}

    def ask_dns(ip):
        try:
            name = socket.gethostbyaddr(ip)[0]
        except OSError:
            return
        # some routers give the address again as the name
        if name != ip:
            dns[ip] = name

    for ip in ips:
        threading.Thread(target=ask_dns, args=(ip,), daemon=True).start()
    # the name that a device gives itself (mDNS), such as raspberrypi.local: each is asked
    # twice, as an answer can get lost
    asked = {".".join(reversed(ip.split("."))) + ".in-addr.arpa": ip for ip in ips}
    own = {}
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sender:
        for _ in range(2):
            for question, ip in asked.items():
                if ip in own:
                    continue
                labels = b"".join(bytes([len(label)]) + label.encode() for label in question.split("."))
                packet = struct.pack(">6H", 0, 0, 1, 0, 0, 0) + labels + b"\0" + struct.pack(">2H", 12, 0x8001)
                for target in (ip, "224.0.0.251"):
                    try:
                        sender.sendto(packet, (target, 5353))
                    except OSError:
                        pass
            end = time.monotonic() + 1.5
            while time.monotonic() < end:
                if select.select([sender], [], [], max(0, end - time.monotonic()))[0]:
                    try:
                        answers = read_dns_answers(sender.recv(9000))
                    except OSError:
                        continue
                    for question in answers.keys() & asked.keys():
                        own[asked[question]] = answers[question]
    return {ip: clean_text(own.get(ip) or dns.get(ip, "")) for ip in ips}


def describe_devices(devices):
    """Returns what is known of each device by MAC address, in the order of the IP addresses"""
    makers = read_makers()
    names = find_names([ip for ips in devices.values() for ip in ips])
    result = {}
    for mac, ips in sorted(devices.items(), key=lambda device: min(map(ipaddress.ip_address, device[1]))):
        ips = sorted(ips, key=ipaddress.ip_address)
        name = next((names[ip] for ip in ips if names[ip]), "")
        result[mac] = {"ip": ", ".join(ips), "maker": describe_maker(mac, makers), "name": name}
    return result


################################################################################
# The devices that you trust

def read_trusted():
    """Returns the devices of the list: what it says about each, by MAC address"""
    text = TRUSTED.read_text(encoding="utf-8-sig", errors="replace") if TRUSTED.exists() else ""
    rows = re.findall(r"^[ \t]*((?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2})\b(.*)", text, re.M | re.I)
    return {mac.lower().replace("-", ":"): note.strip() for mac, note in rows}


def trust(described):
    """Adds devices to the list"""
    text = TRUSTED.read_text(encoding="utf-8-sig", errors="replace") if TRUSTED.exists() else HEADER
    if not text.endswith("\n"):
        text += "\n"
    for mac, device in described.items():
        text += f"{mac}  {', '.join(part for part in (device['name'], device['maker'], device['ip']) if part)}\n"
    # all of it in a new file that takes the place of the old one, so that no half list is read
    new = TRUSTED.with_suffix(".new")
    new.write_text(text, encoding="utf-8")
    new.replace(TRUSTED)


def learn(network):
    """Trusts every device that is on the network now, and returns whether there is any"""
    print_title(f"The first time: every device on {network} now becomes a trusted one")
    devices = {}
    for turn in range(FIRST_SCANS):
        for mac, ips in scan(network).items():
            devices.setdefault(mac, set()).update(ips)
        print(f"  scan {turn + 1} of {FIRST_SCANS}: {len(devices)} devices so far", flush=True)
        if turn < FIRST_SCANS - 1:
            pause(ANSWER_TIME)
    if not devices:
        print(f"No device answers on {network}, so there is nothing to trust yet")
        return False
    described = describe_devices(devices)
    trust(described)
    width = max(len(device["ip"]) for device in described.values())
    for mac, device in described.items():
        print(f"  {device['ip']:<{width}}  {mac}  {device['maker']:<31.31}  {device['name']}".rstrip())
    log(f"trusts the {len(devices)} devices that are on {network} now")
    return True


################################################################################
# The warning

def has_screen():
    """Returns whether a program can open a window on this Linux"""
    return bool(os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY"))


def ask(title, text):
    """Shows a warning until it is answered, and returns whether to trust what it is about"""
    if WINDOWS:
        # OK and Cancel: a letter that you happen to be typing then answers neither, as it
        # would Yes and No, and Enter is Cancel. With a warning sign, before all windows
        text += "\n\nOK: I know it, trust it.\nCancel: do not trust it, and warn me again when it comes back."
        return ctypes.windll.user32.MessageBoxW(None, text, title, 0x1 | 0x30 | 0x100 | 0x40000) == 1
    if has_screen():
        if shutil.which("zenity"):
            code = subprocess.run(["zenity", "--question", "--no-markup", "--default-cancel", "--width=450",
                                   "--title=" + title, "--text=" + text, "--ok-label=Trust it",
                                   "--cancel-label=Do not trust it"],
                                  stderr=subprocess.DEVNULL, check=False).returncode
            if code in (0, 1):
                return code == 0
        if shutil.which("notify-send"):
            subprocess.run(["notify-send", "--urgency=critical", "--", title, text], check=False)
    return False


def write_warning(described, trusted):
    """Returns the title and the text of the warning about new devices"""
    title = "New device on your network" if len(described) == 1 else f"{len(described)} new devices on your network"
    parts = []
    for mac, device in described.items():
        lines = [device["name"], device["maker"], f"IP address: {device['ip']}", f"MAC address: {mac}"]
        for note in trusted.values():
            # a computer with a cable and Wi-Fi answers now with the one card, now with the other
            if set(device["ip"].split(", ")) & set(note.split(", ")):
                lines.append(f"A device that you trust had this IP address:\n{note}\n"
                             "This can be its second network card, such as Wi-Fi next to a cable.")
        parts.append("\n".join(line for line in lines if line))
    text = "Not in the list of the devices that you trust:\n\n" + "\n\n".join(parts[:8])
    if len(parts) > 8:
        text += f"\n\nand {len(parts) - 8} more, which are in {LOG}"
    if any(device["maker"].startswith("private") for device in described.values()):
        text += "\n\nA phone that you know can look new: it changes its private address now and then."
    return title, text


def warn(devices):
    """Warns about new devices, and adds them to the list if you trust them"""
    described = describe_devices(devices)
    for mac, device in described.items():
        log(f"WARNING: new device {device['ip']}  {mac}  {device['maker']}  {device['name']}".rstrip())
    # a device that comes and goes while you are out does not fill the screen with warnings
    described = {mac: device for mac, device in described.items() if mac not in ASKED}
    if not described:
        return
    if sys.stdout and sys.stdout.isatty():
        print("\a", end="", flush=True)
    ASKED.update(described)
    try:
        if ask(*write_warning(described, read_trusted())):
            trust(described)
            log("trusted from now on: " + ", ".join(described))
    finally:
        ASKED.difference_update(described)


################################################################################
# The watch

def print_title(title):
    """Prints a title with a line of # above it"""
    print("#" * 80 + "\n" + title, flush=True)


def log(text):
    """Writes a line with the time to the log and to the screen"""
    line = time.strftime("%Y-%m-%d %H:%M:%S  ") + text
    print(line, flush=True)
    try:
        with open(LOG, "a", encoding="utf-8") as file:
            file.write(line + "\n")
    except OSError as error:
        print(f"could not write to {LOG}: {error}", flush=True)


def pause(seconds):
    """Waits, and ends the script when another one asks it to stop"""
    end = time.monotonic() + seconds
    while True:
        if STOP.exists():
            STOP.unlink()
            log("stopped")
            sys.exit()
        left = end - time.monotonic()
        if left <= 0:
            return
        time.sleep(min(1, left))


def lock():
    """Returns the lock file, held until it is closed or the script ends, or None when another has it"""
    file = open(FOLDER / "lock", "w", encoding="ascii")
    try:
        if WINDOWS:
            import msvcrt
            msvcrt.locking(file.fileno(), msvcrt.LK_NBLCK, 1)
        else:
            import fcntl
            fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        file.close()
        return None
    return file


def stop_other():
    """Stops the lan_watch that runs already, if there is one, and returns the lock file"""
    for _ in range(60):
        file = lock()
        if file:
            STOP.unlink(missing_ok=True)
            return file
        STOP.touch()
        time.sleep(0.5)
    sys.exit("The lan_watch that runs already does not stop")


def set_autostart(command):
    """Makes a command start after every login, or nothing any more when it is None"""
    if WINDOWS:
        import winreg
        with winreg.CreateKey(winreg.HKEY_CURRENT_USER, RUN_KEY) as key:
            if command:
                winreg.SetValueEx(key, "lan_watch", 0, winreg.REG_SZ, subprocess.list2cmdline(command))
            else:
                try:
                    winreg.DeleteValue(key, "lan_watch")
                except FileNotFoundError:
                    pass
    elif command:
        DESKTOP_FILE.parent.mkdir(parents=True, exist_ok=True)
        words = " ".join(f'"{word}"' for word in command)
        DESKTOP_FILE.write_text(f"[Desktop Entry]\nType=Application\nName=lan_watch\nExec={words}\n"
                                "Comment=Warns when a new device joins the network\n", encoding="utf-8")
    else:
        DESKTOP_FILE.unlink(missing_ok=True)


def start_background(command):
    """Starts a command that goes on when this window closes"""
    flags = {"creationflags": subprocess.DETACHED_PROCESS} if WINDOWS else {"start_new_session": True}
    subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                     stderr=subprocess.DEVNULL, cwd=FOLDER, **flags)


def look(network, seen):
    """Scans once, and warns about the devices that are new: seen has the time when each device
    that you do not trust was last there"""
    devices = scan(network)
    trusted = read_trusted()
    # where none of your devices is, it is the network of somebody else, as with a laptop
    if not devices.keys() & trusted.keys():
        return
    # not the time of day, which can jump, as when Windows sets a clock that was wrong
    now = time.monotonic()
    new = {mac: ips for mac, ips in devices.items() if mac not in trusted}
    joined = {mac: ips for mac, ips in new.items() if mac not in seen or now - seen[mac] > AWAY}
    seen.update(dict.fromkeys(new, now))
    if joined:
        # at the same time as the next scans, as the answer to the warning can take hours
        threading.Thread(target=warn, args=(joined,), daemon=True).start()


def watch(given, every):
    """Looks for new devices again and again"""
    seen = {}
    watched = ""
    while True:
        try:
            # found again each time: the cable can be out, and a laptop can be elsewhere
            network = given or find_network()
            if not network and watched is not None:
                log("no network to watch: not connected, or a VPN is in the way (see --network)")
            elif network and (TRUSTED.exists() or learn(network)):
                if network != watched:
                    log(f"watches {network} every {every} seconds; {len(read_trusted())} trusted devices")
                look(network, seen)
            watched = network
        except (OSError, subprocess.SubprocessError) as error:
            # a file that is open elsewhere, say: the next scan can go well
            log(f"this scan failed: {error}")
        pause(every)


def read_network(text):
    """Returns the network that an option gives, when it is one that can be scanned"""
    try:
        network = ipaddress.ip_network(text, strict=False)
    except ValueError:
        raise argparse.ArgumentTypeError(f"not a network such as 192.168.2.0/24: {text}") from None
    if network.version != 4 or not 20 <= network.prefixlen <= 30:
        raise argparse.ArgumentTypeError(f"an IPv4 network from /20 (4094 addresses) to /30, not {text}")
    return network


def main():
    """Reads the options and does what they say"""
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter,
                                     usage="lan_watch.py [options]")
    parser.add_argument("--every", type=int, default=60, metavar="SECONDS", help="the time between two scans")
    parser.add_argument("--network", type=read_network, help="the network to watch, such as 192.168.2.0/24")
    choice = parser.add_mutually_exclusive_group()
    choice.add_argument("--autostart", action="store_true", help="watch in the background, now and after every login")
    choice.add_argument("--no-autostart", action="store_true", help="stop that")
    options = parser.parse_args()
    if options.every < 10:
        parser.error("--every takes 10 seconds or more")
    # a name with letters that the screen does not have must not stop the script
    if sys.stdout:
        sys.stdout.reconfigure(errors="replace")
    FOLDER.mkdir(parents=True, exist_ok=True)

    if options.no_autostart:
        set_autostart(None)
        stop_other()
        print("lan_watch does not run in the background any more, and does not start after a login")
        return
    if options.autostart:
        held = stop_other()
        network = options.network or find_network()
        # here, where you see which devices it trusts
        if not TRUSTED.exists() and network:
            learn(network)
        python = Path(sys.executable)
        # the Python without a window
        if WINDOWS and python.with_name("pythonw.exe").exists():
            python = python.with_name("pythonw.exe")
        command = [str(python), str(Path(__file__).resolve()), "--every", str(options.every)]
        if options.network:
            command += ["--network", str(options.network)]
        set_autostart(command)
        held.close()
        start_background(command)
        print_title("lan_watch runs in the background now, and starts again after every login")
        print(f"The devices that you trust: {TRUSTED}\nThe warnings:               {LOG}\n"
              "To stop it:                 --no-autostart")
        if not WINDOWS and not has_screen():
            print("There is no desktop here, as over ssh, so for now the warnings are only in the log")
        return

    held = lock()
    if not held:
        sys.exit("lan_watch runs already. If it is in the background, --no-autostart stops it")
    STOP.unlink(missing_ok=True)
    print_title("Watching the network for new devices; Ctrl+C to stop")
    print(f"The devices that you trust: {TRUSTED}\nThe warnings:               {LOG}")
    watch(options.network, options.every)


def log_error(kind, error, trace, _=None):
    """Writes an error that nothing expected to the log, as the background has no screen"""
    log("ERROR, please report it: " + "".join(traceback.format_exception(kind, error, trace)))


if __name__ == "__main__":
    threading.excepthook = lambda problem: log_error(*problem)
    try:
        main()
    except KeyboardInterrupt:
        print("\nStopped")
        sys.exit(130)
    except Exception:
        log_error(*sys.exc_info())
        sys.exit(1)
