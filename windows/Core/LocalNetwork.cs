using System.Net;
using System.Net.Sockets;

namespace InterTwin.Core;

/// <summary>
/// Tells addresses at home from those on the internet. Even if a router or firewall lets a stranger from
/// the internet through by mistake, InterTwin doesn't talk to them.
/// </summary>
public static class LocalNetwork
{
    public static bool Contains(IPAddress address)
    {
        if (address.AddressFamily != AddressFamily.InterNetwork) { return false; }
        byte[] parts = address.GetAddressBytes();
        return parts[0] switch
        {
            10 or 127 => true, // 127 is this PC itself
            172 => parts[1] is >= 16 and <= 31,
            192 => parts[1] == 168,
            169 => parts[1] == 254, // two computers connected directly by cable
            _ => false,
        };
    }
}
