using System;
using System.Globalization;
using System.Linq;
using System.Security.Cryptography;
using System.Text;

namespace InterTwin.Core;

/// <summary>The calculations behind the 6-digit pairing code. See protocol/README.md.</summary>
public static class Pairing
{
    public const int SecretSize = 32;
    public const int MacIdSize = 16;

    public static byte[] RandomSecret()
    {
        byte[] bytes = new byte[SecretSize];
        using RandomNumberGenerator random = RandomNumberGenerator.Create();
        random.GetBytes(bytes);
        return bytes;
    }

    public static byte[] Commitment(byte[] pcNonce) => Hash(Encoding.ASCII.GetBytes("InterTwin commit v1"), pcNonce);

    public static string Code(byte[] certificateHash, byte[] macNonce, byte[] pcNonce)
    {
        byte[] hash = Hash(Encoding.ASCII.GetBytes("InterTwin code v1"), certificateHash, macNonce, pcNonce);
        uint number = ((uint)hash[0] << 24) | ((uint)hash[1] << 16) | ((uint)hash[2] << 8) | hash[3];
        return (number % 1_000_000).ToString("D6", CultureInfo.InvariantCulture);
    }

    public static byte[] Hash(params byte[][] parts)
    {
        using SHA256 sha = SHA256.Create();
        return sha.ComputeHash(parts.SelectMany(part => part).ToArray());
    }

    /// <summary>Compares without stopping at the first difference, so timing reveals nothing.</summary>
    public static bool SameSecret(byte[] a, byte[] b)
    {
        if (a.Length != b.Length) { return false; }
        int difference = 0;
        for (int i = 0; i < a.Length; i++) { difference |= a[i] ^ b[i]; }
        return difference == 0;
    }
}
