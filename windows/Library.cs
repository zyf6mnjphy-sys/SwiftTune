using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

namespace SwiftTune
{
    public sealed class Song
    {
        public string Path, Title, Artist, Album;
        public double Duration;
        public List<string> Copies = new List<string>();

        public string Location()
        {
            return File.Exists(Path) ? Path : Copies.FirstOrDefault(File.Exists);
        }
        public string Label()
        {
            return String.IsNullOrWhiteSpace(Artist) ? Title : Artist + " - " + Title;
        }
    }

    public sealed class Playlist
    {
        public string Name { get; set; }
        public List<string> Tracks = new List<string>();
        public override string ToString() { return Name; }
    }

    public sealed class Library
    {
        public int Version = 1;
        public List<Song> Songs = new List<Song>();
        public List<string> Roots = new List<string>();
        public List<Playlist> Playlists = new List<Playlist>();
        public List<string> Queue = new List<string>();
        public int Index = -1, Mode, Volume = 65;
        public string SyncFolder;
        public bool AutoCopy;
        public static readonly string[] Extensions = { ".flac", ".m4a", ".mp3", ".wav", ".aac", ".wma", ".aiff", ".aif", ".ogg", ".opus", ".alac" };

        static JavaScriptSerializer Json()
        {
            return new JavaScriptSerializer { MaxJsonLength = 128 * 1024 * 1024 };
        }

        public static Library Load(string path)
        {
            if (!File.Exists(path)) return new Library();
            var value = Json().Deserialize<Library>(File.ReadAllText(path));
            if (value == null || value.Version != 1 || value.Songs == null || value.Queue == null ||
                value.Playlists == null || value.Roots == null || value.Mode < 0 || value.Mode > 3 ||
                value.Volume < 0 || value.Volume > 100)
                throw new InvalidDataException("曲库格式不受支持，已保留原文件。");
            return value;
        }

        public void Save(string path)
        {
            string temp = path + ".tmp";
            File.WriteAllText(temp, Json().Serialize(this));
            if (File.Exists(path)) File.Replace(temp, path, path + ".bak");
            else File.Move(temp, path);
        }

        public IEnumerable<Song> Resolve(IEnumerable<string> tracks)
        {
            var index = Songs.ToDictionary(t => t.Path, StringComparer.OrdinalIgnoreCase);
            return tracks.Where(index.ContainsKey).Select(id => index[id]);
        }

        public static bool IsAudio(string path)
        {
            return Extensions.Contains(Path.GetExtension(path), StringComparer.OrdinalIgnoreCase);
        }

        // Skip directory links to avoid loops. Do not lose playlists for disconnected drives.
        public static List<Song> Scan(IEnumerable<string> locations, HashSet<string> known, out int skipped)
        {
            skipped = 0;
            var songs = new List<Song>();
            var stack = new Stack<string>(locations);
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            while (stack.Count != 0)
            {
                string path = stack.Pop();
                if (!seen.Add(path)) continue;
                try
                {
                    var attrs = File.GetAttributes(path);
                    if ((attrs & FileAttributes.ReparsePoint) != 0) continue;
                    if ((attrs & FileAttributes.Directory) != 0)
                    {
                        foreach (var child in Directory.EnumerateFileSystemEntries(path)) stack.Push(child);
                    }
                    else if (IsAudio(path) && known.Add(path))
                    {
                        var song = Tracklist.Split(Path.GetFileNameWithoutExtension(path));
                        song.Path = path;
                        Metadata.Read(song);
                        songs.Add(song);
                    }
                }
                catch (IOException) { skipped++; }
                catch (UnauthorizedAccessException) { skipped++; }
            }
            return songs.OrderBy(t => t.Title).ToList();
        }

        public HashSet<string> KnownPaths()
        {
            return new HashSet<string>(Songs.SelectMany(t => t.Copies.Concat(new [] { t.Path })), StringComparer.OrdinalIgnoreCase);
        }

        public static string SafeName(string name)
        {
            string text = new string(name.Select(c => Path.GetInvalidFileNameChars().Contains(c) ? '_' : c)
                .Take(100).ToArray()).Trim(' ', '.');
            if (text.Length == 0) text = "未命名";
            return Regex.IsMatch(text, @"^(CON|PRN|AUX|NUL|COM[0-9¹²³]|LPT[0-9¹²³]) *(?:[.]|$)", RegexOptions.IgnoreCase) ? "_" + text : text;
        }

        static bool Identical(string a, string b)
        {
            if (String.Equals(a, b, StringComparison.OrdinalIgnoreCase)) return true;
            using (var left = File.OpenRead(a))
            using (var right = File.OpenRead(b))
            {
                if (left.Length != right.Length) return false;
                byte[] x = new byte[65536], y = new byte[65536];
                int n;
                while ((n = left.Read(x, 0, x.Length)) > 0)
                {
                    if (right.Read(y, 0, n) != n) return false;
                    for (int i = 0; i < n; i++) if (x[i] != y[i]) return false;
                }
                return true;
            }
        }

        public static string Publish(string temp, string folder, string stem, string extension, bool match)
        {
            for (int i = 1; i < 10000; i++)
            {
                string destination = Path.Combine(folder, SafeName(stem) + (i == 1 ? "" : " (" + i + ")") + extension);
                try { File.Move(temp, destination); return destination; }
                catch (IOException)
                {
                    if (!File.Exists(destination)) throw;
                    if (match && Identical(temp, destination)) return destination;
                }
            }
            throw new IOException("同名文件过多");
        }

        public static string CopyTo(Song song, string target)
        {
            string source = song.Location();
            if (source == null || !Directory.Exists(target)) throw new IOException("歌曲或同步目录不可用");
            if (String.Equals(Path.GetDirectoryName(source), target, StringComparison.OrdinalIgnoreCase)) return source;
            string temp = Path.Combine(target, "." + Guid.NewGuid().ToString("N") + ".tmp");
            try
            {
                File.Copy(source, temp);
                File.SetAttributes(temp, FileAttributes.Normal);
                string dest = Publish(temp, target, song.Label(), Path.GetExtension(source), true);
                if (File.Exists(temp)) File.Delete(temp);
                string lyric = Path.ChangeExtension(source, ".lrc"), sidecar = Path.ChangeExtension(dest, ".lrc");
                if (File.Exists(lyric) && !File.Exists(sidecar))
                {
                    File.Copy(lyric, temp);
                    File.SetAttributes(temp, FileAttributes.Normal);
                    try { File.Move(temp, sidecar); }
                    catch (IOException) { if (!File.Exists(sidecar)) throw; }
                }
                return dest;
            }
            finally { if (File.Exists(temp)) File.Delete(temp); }
        }
    }

    internal static class Metadata
    {
        // Read Windows property handlers on the scan worker, without launching a player.
        public static void Read(Song song)
        {
            object shell = null, folder = null, item = null;
            try
            {
                var type = Type.GetTypeFromProgID("Shell.Application");
                if (type == null) return;
                shell = Activator.CreateInstance(type);
                folder = ((dynamic)shell).NameSpace(Path.GetDirectoryName(song.Path));
                if (folder == null) return;
                item = ((dynamic)folder).ParseName(Path.GetFileName(song.Path));
                if (item == null) return;
                string title = ((dynamic)item).ExtendedProperty("System.Title") as string;
                object artists = ((dynamic)item).ExtendedProperty("System.Music.Artist");
                string artist = artists is string[] ? String.Join(", ", (string[])artists) : artists as string;
                string album = ((dynamic)item).ExtendedProperty("System.Music.AlbumTitle") as string;
                object length = ((dynamic)item).ExtendedProperty("System.Media.Duration");
                if (length is ulong || length is long || length is double) song.Duration = Convert.ToDouble(length) / TimeSpan.TicksPerSecond;
                if (!String.IsNullOrWhiteSpace(title)) song.Title = title;
                if (!String.IsNullOrWhiteSpace(artist)) song.Artist = artist;
                song.Album = album;
            }
            catch (COMException) { }
            catch (Microsoft.CSharp.RuntimeBinder.RuntimeBinderException) { }
            finally
            {
                if (item != null && Marshal.IsComObject(item)) Marshal.ReleaseComObject(item);
                if (folder != null && Marshal.IsComObject(folder)) Marshal.ReleaseComObject(folder);
                if (shell != null && Marshal.IsComObject(shell)) Marshal.ReleaseComObject(shell);
            }
        }
    }

    internal sealed class Lyric
    {
        public double Time;
        public string Text;
        public override string ToString() { return Text; }
        public static List<Lyric> Parse(string text)
        {
            var stamp = new Regex(@"\[(\d{1,3}):([0-5]\d)(?:[.:](\d{1,3}))?\]");
            var offset = Regex.Match(text, @"\[offset:([+-]?\d{1,8})\]", RegexOptions.IgnoreCase);
            double delta = offset.Success ? Int32.Parse(offset.Groups[1].Value) / 1000.0 : 0;
            var result = new List<Lyric>();
            foreach (string line in text.Split('\n'))
            {
                string words = Regex.Replace(stamp.Replace(line, ""), @"<\d{1,3}:[0-5]\d(?:[.:]\d{1,3})?>", "").Trim();
                foreach (Match m in stamp.Matches(line))
                {
                    double time = Int32.Parse(m.Groups[1].Value) * 60 + Int32.Parse(m.Groups[2].Value)
                        + Int32.Parse(m.Groups[3].Value.PadRight(3, '0')) / 1000.0;
                    result.Add(new Lyric { Time = Math.Max(0, time + delta), Text = words });
                }
            }
            return result.OrderBy(x => x.Time).ToList();
        }
    }
}
