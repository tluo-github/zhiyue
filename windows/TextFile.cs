using System.Text;

namespace Zhiyue;

/// How a file stores its text, so saving keeps its encoding, BOM and line endings.
internal sealed record TextFormat(Encoding Encoding, bool HasBom, string NewLine)
{
    public static readonly TextFormat Default = new(new UTF8Encoding(false), false, "\n");
}

/// Text with `\n` line endings. `Format` is null when the bytes could not be decoded
/// without loss; such a file can be read but must not be written back.
internal sealed record TextFile(string Text, TextFormat? Format)
{
    static TextFile() => Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);

    public static TextFile Read(string path)
    {
        // Editors may still hold the file open.
        using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        using var buffer = new MemoryStream();
        stream.CopyTo(buffer);
        return Decode(buffer.ToArray());
    }

    public static TextFile Decode(byte[] bytes)
    {
        Encoding[] candidates =
        [
            new UTF8Encoding(true, true),
            new UnicodeEncoding(false, true, true),
            new UnicodeEncoding(true, true, true),
        ];
        foreach (var encoding in candidates)
        {
            var bom = encoding.GetPreamble();
            if (bytes.AsSpan().StartsWith(bom) && TryDecode(encoding, bytes, bom.Length) is { } text)
                return Create(text, encoding, true);
        }
        if (TryDecode(candidates[0], bytes, 0) is { } utf8)
            return Create(utf8, candidates[0], false);

        // Older Chinese files. GB18030 is a superset of GBK and GB2312.
        var gb = Encoding.GetEncoding("GB18030", EncoderFallback.ExceptionFallback, DecoderFallback.ExceptionFallback);
        if (TryDecode(gb, bytes, 0) is { } gbText)
            return Create(gbText, gb, false);

        return new TextFile(Normalize(Encoding.UTF8.GetString(bytes)), null);
    }

    public static byte[] Encode(string text, TextFormat format)
    {
        var body = format.Encoding.GetBytes(format.NewLine == "\n" ? text : text.Replace("\n", format.NewLine));
        return format.HasBom ? [.. format.Encoding.GetPreamble(), .. body] : body;
    }

    /// Replaces the file in one step, so a failed save never leaves half a document.
    public static void Write(string path, string text, TextFormat format)
    {
        var bytes = Encode(text, format);
        var info = new FileInfo(path);
        if (info.Exists && info.IsReadOnly) throw new UnauthorizedAccessException($"{info.Name} is read-only.");
        if (!info.Exists || info.LinkTarget is not null)
        {
            File.WriteAllBytes(path, bytes);
            return;
        }

        var temp = $"{path}.{Guid.NewGuid():N}.tmp";
        try
        {
            File.WriteAllBytes(temp, bytes);
            File.Replace(temp, path, null); // Keeps the original's permissions and attributes.
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or PlatformNotSupportedException)
        {
            // Some folders and network shares do not allow this; write the file itself.
            File.WriteAllBytes(path, bytes);
        }
        finally
        {
            try { File.Delete(temp); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        }
    }

    public static string Normalize(string text) => text.Replace("\r\n", "\n").Replace('\r', '\n');

    /// CJK characters plus whitespace-separated words, and minutes at 240 per minute.
    public static (int Words, int Minutes) Stats(string text)
    {
        var words = 0;
        var inWord = false;
        foreach (var c in text)
        {
            if (c is (>= '\u4E00' and <= '\u9FFF') or (>= '\u3400' and <= '\u4DBF'))
            {
                words++;
                inWord = false;
            }
            else if (char.IsWhiteSpace(c)) inWord = false;
            else if (!inWord)
            {
                words++;
                inWord = true;
            }
        }
        return (words, Math.Max(1, (int)Math.Ceiling(words / 240.0)));
    }

    private static string? TryDecode(Encoding encoding, byte[] bytes, int offset)
    {
        try { return encoding.GetString(bytes, offset, bytes.Length - offset); }
        catch (DecoderFallbackException) { return null; }
    }

    private static TextFile Create(string text, Encoding encoding, bool hasBom)
    {
        var crlf = 0;
        var lf = 0;
        for (var i = 0; i < text.Length; i++)
        {
            if (text[i] != '\n') continue;
            if (i > 0 && text[i - 1] == '\r') crlf++;
            else lf++;
        }
        return new TextFile(Normalize(text), new TextFormat(encoding, hasBom, crlf > lf ? "\r\n" : "\n"));
    }
}
