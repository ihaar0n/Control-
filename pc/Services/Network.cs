using System.Net.NetworkInformation;
using System.Net.Sockets;

namespace Control.Services;

public static class Network
{
    /// <summary>IPv4 locales de adaptadores activos (Wi-Fi y Ethernet primero), sin virtuales.</summary>
    public static List<string> LanAddresses()
    {
        var list = new List<(int rank, string ip)>();
        try
        {
            foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus != OperationalStatus.Up) continue;
                if (ni.NetworkInterfaceType is NetworkInterfaceType.Loopback or NetworkInterfaceType.Tunnel) continue;
                var desc = (ni.Description + " " + ni.Name).ToLowerInvariant();
                if (desc.Contains("virtual") || desc.Contains("vmware") || desc.Contains("hyper-v") || desc.Contains("vethernet")
                    || desc.Contains("wsl") || desc.Contains("tap") || desc.Contains("vpn") || desc.Contains("bluetooth")) continue;
                var props = ni.GetIPProperties();
                var hasGateway = props.GatewayAddresses.Any(g => g.Address.AddressFamily == AddressFamily.InterNetwork && !g.Address.Equals(System.Net.IPAddress.Any));
                foreach (var ua in props.UnicastAddresses)
                {
                    if (ua.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                    var ip = ua.Address.ToString();
                    if (ip.StartsWith("169.254.")) continue;
                    var rank = (hasGateway ? 0 : 10) + (ni.NetworkInterfaceType == NetworkInterfaceType.Wireless80211 ? 1 : 0);
                    list.Add((rank, ip));
                }
            }
        }
        catch { }

        return list.OrderBy(x => x.rank).Select(x => x.ip).Distinct().ToList();
    }

    /// <summary>MAC y dirección de difusión del adaptador de la red de casa (para encender el PC a distancia).</summary>
    public static (string? mac, string? broadcast) WakeInfo()
    {
        try
        {
            var first = LanAddresses().FirstOrDefault();
            if (first is null) return (null, null);
            foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                foreach (var ua in ni.GetIPProperties().UnicastAddresses)
                {
                    if (ua.Address.ToString() != first) continue;
                    var mac = string.Join(":", ni.GetPhysicalAddress().GetAddressBytes().Select(b => b.ToString("X2")));
                    string? bcast = null;
                    if (ua.IPv4Mask is { } mask)
                    {
                        var ip = ua.Address.GetAddressBytes();
                        var m = mask.GetAddressBytes();
                        bcast = string.Join(".", ip.Select((b, i) => (byte)(b | ~m[i])));
                    }

                    return (mac.Length >= 17 ? mac : null, bcast);
                }
            }
        }
        catch { }

        return (null, null);
    }
}
