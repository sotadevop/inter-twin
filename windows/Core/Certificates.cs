using System;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;

namespace InterTwin.Core;

/// <summary>Creates the self-signed certificate that identifies this PC to a paired Mac.</summary>
public static class Certificates
{
    public static byte[] CreatePfx()
    {
        using RSA key = RSA.Create(3072);
        CertificateRequest request = new("CN=InterTwin", key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        // Only for signatures, which Apple's TLS insists on. Older TLS methods that encrypt with this key are
        // ruled out: with those, a key stolen later could decrypt everything that was recorded before.
        request.CertificateExtensions.Add(new X509KeyUsageExtension(X509KeyUsageFlags.DigitalSignature, critical: true));
        request.CertificateExtensions.Add(new X509EnhancedKeyUsageExtension(
            new OidCollection { new Oid("1.3.6.1.5.5.7.3.1") }, critical: false)); // TLS server

        DateTimeOffset now = DateTimeOffset.UtcNow;
        using X509Certificate2 certificate = request.CreateSelfSigned(now.AddDays(-1), now.AddYears(10));
        return certificate.Export(X509ContentType.Pfx);
    }

    /// <summary>Windows can only use the key for TLS after a round trip through the PFX format.</summary>
    public static X509Certificate2 Load(byte[] pfx) =>
#if NET
        X509CertificateLoader.LoadPkcs12(pfx, null);
#else
        new(pfx, (string?)null, X509KeyStorageFlags.UserKeySet);
#endif
}
