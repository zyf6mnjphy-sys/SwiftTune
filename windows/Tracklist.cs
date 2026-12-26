using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;

namespace SwiftTune
{
    internal sealed class Row
    {
        public string Start { get; set; }
        public string End { get; set; }
        public string Artist { get; set; }
        public string Title { get; set; }
        public string FilePath { get; set; }
        public string Source;
    }

    internal static class Tracklist
    {
        static readonly Regex Timestamp = new Regex(@"(?<![\d:])(?:\d{1,2}:)?\d{1,3}:[0-5]\d(?:[.,]\d{1,3})?(?![\d:])");
        static readonly Regex Prefix = new Regex(@"^\s*(?:\d{1,3}\s*[.、．)）:：]\s*|[-•·*]\s+)");
        static string Normal(string text) { return Regex.Replace((text ?? "").ToLowerInvariant(), @"[^\p{L}\d]", ""); }

        public static Song Split(string line)
        {
            string text = Prefix.Replace(line, "").Trim();
            var quoted = Regex.Match(text, @"^(.*?)《(.+?)》(.*)$");
            if (quoted.Success) return new Song { Title = quoted.Groups[2].Value.Trim(), Artist =
                (quoted.Groups[1].Value + quoted.Groups[3].Value).Trim(' ', '-', '—') };
            var match = Regex.Match(text, @"^(.+?)\s*(?: - | – | — | / |｜|\||—|-)\s*(.+)$");
            if (match.Success) return new Song { Artist = match.Groups[1].Value.Trim(), Title = match.Groups[2].Value.Trim() };
            return new Song { Artist = "", Title = text };
        }

        public static double Time(string text)
        {
            if (String.IsNullOrWhiteSpace(text)) return -1;
            string[] parts = text.Trim().Replace(',', '.').Split(':');
            double value = 0;
            if (parts.Length > 3) throw new FormatException("时间格式应为 分:秒 或 时:分:秒");
            for (int i = 0; i < parts.Length; i++)
            {
                double n;
                if (!Double.TryParse(parts[i], NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out n)
                    || (i > 0 && n >= 60) || n < 0 || Double.IsNaN(n)) throw new FormatException("请更正时间 " + text);
                value = value * 60 + n;
            }
            if (value > 360000) throw new FormatException("时间超出范围");
            return value;
        }

        public static string Format(double value)
        {
            return String.Format(CultureInfo.InvariantCulture, "{0}:{1:00}", (int)value / 60, (int)value % 60);
        }

        public static List<Row> Parse(string text)
        {
            var rows = new List<Row>();
            foreach (string original in text.Split('\n'))
            {
                string line = original.Trim();
                if (line.Length == 0 || line.Length > 2000) continue;
                var stamps = Timestamp.Matches(line);
                string start = "", end = "";
                if (stamps.Count > 0)
                {
                    var first = stamps[0];
                    int length = first.Length;
                    start = first.Value;
                    if (stamps.Count >= 2 && Regex.IsMatch(line.Substring(first.Index + first.Length, stamps[1].Index - first.Index - first.Length),
                        @"^[\s\]\[（）()]*[-–—~～至][\s\]\[（）()]*$"))
                    {
                        end = stamps[1].Value;
                        length = stamps[1].Index + stamps[1].Length - first.Index;
                    }
                    line = line.Remove(first.Index, length);
                }
                else if (!Prefix.IsMatch(line)) continue;
                Song s = Split(line.Trim(" \t[]【】()（）-–—~～|:：".ToCharArray()));
                if (s.Title.Length == 0) continue;
                rows.Add(new Row { Title = s.Title, Artist = s.Artist, Start = start, End = end });
            }
            var timed = rows.Where(x => x.Start != "").OrderBy(x => Time(x.Start)).ToList();
            for (int i = 0; i < timed.Count - 1; i++)
                if (timed[i].End == "" && Time(timed[i+1].Start) > Time(timed[i].Start)) timed[i].End = timed[i+1].Start;
            return rows;
        }

        public static void MatchRows(List<Row> rows, IEnumerable<Song> songs)
        {
            var index = songs.ToLookup(s => Normal(s.Title));
            foreach (var row in rows.Where(r => String.IsNullOrEmpty(r.FilePath)))
            {
                string artist = Normal(row.Artist);
                var matched = index[Normal(row.Title)].Where(s => artist == "" || artist == Normal(s.Artist))
                    .OrderByDescending(s => Regex.IsMatch(s.Path, @"\.(flac|wav|alac)$", RegexOptions.IgnoreCase))
                    .FirstOrDefault(s => s.Location() != null);
                if (matched != null) row.FilePath = matched.Path;
            }
        }

        public static string VideoId(string value)
        {
            var m = Regex.Match(value.Trim(), @"^(?:https?://(?:(?:www|m)\.)?bilibili\.com/video/)?(BV[A-Za-z0-9]{10})(?:[/?#].*)?$");
            if (!m.Success) throw new FormatException("请输入 BV 号或 B 站视频链接。");
            return m.Groups[1].Value;
        }

        public static List<Row> Video(string id, CancellationToken token)
        {
            var req = (HttpWebRequest)WebRequest.Create("https://api.bilibili.com/x/web-interface/view?bvid=" + id);
            req.Timeout = req.ReadWriteTimeout = 15000;
            req.Referer = "https://www.bilibili.com/";
            req.UserAgent = "SwiftTune/1.0";
            using (token.Register(req.Abort))
            using (var response = req.GetResponse())
            using (var reader = new StreamReader(response.GetResponseStream()))
                return Decode(reader.ReadToEnd(), id);
        }

        public static List<Row> Decode(string json, string id)
        {
            var parsed = new JavaScriptSerializer().Deserialize<Dictionary<string,object>>(json);
            if (Convert.ToInt32(parsed["code"]) != 0) throw new IOException("未获取到公开视频，请粘贴歌单文本。");
            var data = (Dictionary<string,object>)parsed["data"];
            var pages = (System.Collections.IList)data["pages"];
            string url = "https://www.bilibili.com/video/" + id;
            if (pages.Count > 1)
            {
                var rows = new List<Row>();
                foreach (Dictionary<string,object> page in pages)
                {
                    var song = Split(page["part"].ToString());
                    rows.Add(new Row { Artist = song.Artist, Title = song.Title, Source = url + "?p=" + Convert.ToInt32(page["page"]),
                        Start = "0:00", End = Format(Convert.ToDouble(page["duration"])) });
                }
                return rows;
            }
            var result = Parse(data["desc"].ToString());
            foreach (var row in result) row.Source = url;
            return result;
        }
    }

    internal static class AudioImport
    {
        public static string Local(string file)
        {
            return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SwiftTune", "Tools", file);
        }

        static string Find(string file)
        {
            if (File.Exists(Local(file))) return Local(file);
            foreach (string part in Environment.GetEnvironmentVariable("PATH").Split(';'))
            {
                string directory = part.Trim(' ', '"');
                if (!Regex.IsMatch(directory, @"^[A-Za-z]:[\\/]")) continue;
                string path = Path.Combine(directory, file);
                if (File.Exists(path)) return path;
            }
            throw new FileNotFoundException("未找到 " + file + "，请运行 windows\\tools.ps1 安装。");
        }

        static string Quote(string arg)
        {
            // Escape embedded quotes and trailing backslashes for Windows argv parsing.
            return "\"" + Regex.Replace(arg, "(\\\\*)\"", "$1$1\\\"").TrimEnd('\\') +
                new string('\\', 2 * (arg.Length - arg.TrimEnd('\\').Length)) + "\"";
        }

        static void Run(string file, string folder, CancellationToken token, params string[] args)
        {
            token.ThrowIfCancellationRequested();
            using (var p = Process.Start(new ProcessStartInfo(Find(file), String.Join(" ", args.Select(Quote))) {
                WorkingDirectory = folder, UseShellExecute = false, CreateNoWindow = true }))
            {
                try
                {
                    var clock = Stopwatch.StartNew();
                    while (!p.WaitForExit(200))
                    {
                        token.ThrowIfCancellationRequested();
                        if (clock.Elapsed.TotalMinutes > 30) throw new TimeoutException(file + " 超时");
                    }
                    if (p.ExitCode != 0) throw new IOException(file + " 运行失败，请确认来源可用。");
                }
                finally { if (!p.HasExited) { p.Kill(); p.WaitForExit(3000); } }
            }
        }

        public static string Fetch(string url, string cache, CancellationToken token)
        {
            if (!Regex.IsMatch(url, @"^https://www\.bilibili\.com/video/BV[A-Za-z0-9]{10}(?:\?p=[0-9]+)?$")) throw new InvalidDataException("来源无效");
            string output = Path.Combine(cache, Guid.NewGuid().ToString("N") + ".media");
            Run("yt-dlp.exe", cache, token, "--ignore-config", "--no-playlist", "--no-progress", "--retries", "1",
                "--socket-timeout", "20", "-f", "bestaudio/best", "-o", output, "--", url);
            return output;
        }

        public static void CheckDownloader(string cache)
        {
            Run("yt-dlp.exe", cache, CancellationToken.None, "--ignore-config", "--version");
        }

        public static Song Slice(Row row, int i, string source, string destination, CancellationToken token)
        {
            double from = Tracklist.Time(row.Start), to = Tracklist.Time(row.End);
            if (from < 0 || (to >= 0 && to <= from)) throw new FormatException("请更正第 " + i + " 行时间");
            string temp = Path.Combine(destination, "." + Guid.NewGuid().ToString("N") + ".m4a");
            var song = new Song { Title = row.Title, Artist = row.Artist, Duration = to > from ? to - from : 0 };
            var args = new List<string> { "-nostdin", "-loglevel", "error", "-n", "-ss", from.ToString(CultureInfo.InvariantCulture),
                "-protocol_whitelist", "file,pipe", "-i", source, "-vn", "-c:a", "aac", "-b:a", "256k",
                "-metadata", "title=" + song.Title, "-metadata", "artist=" + song.Artist };
            if (to >= 0) { args.Add("-t"); args.Add((to - from).ToString(CultureInfo.InvariantCulture)); }
            args.Add(temp);
            try
            {
                Run("ffmpeg.exe", destination, token, args.ToArray());
                if (new FileInfo(temp).Length < 512) throw new IOException("音频过短");
                song.Path = Library.Publish(temp, destination, i.ToString("00") + " " + song.Label(), ".m4a", false);
                Metadata.Read(song);
                return song;
            }
            finally { if (File.Exists(temp)) File.Delete(temp); }
        }
    }
}
