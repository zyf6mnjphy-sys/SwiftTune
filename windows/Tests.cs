using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using System.Windows.Forms;
using System.Windows.Media;

namespace SwiftTune
{
    internal static class Tests
    {
        static void Check(bool success, string name)
        {
            if (!success) throw new Exception("Test failed: " + name);
        }

        static void Wave(string path)
        {
            const int rate = 22050;
            using (var file = new BinaryWriter(File.Create(path)))
            {
                file.Write(0x46464952); file.Write(36 + rate * 2);
                file.Write(0x45564157); file.Write(0x20746d66); file.Write(16); file.Write((short)1);
                file.Write((short)1); file.Write(rate); file.Write(rate * 2); file.Write((short)2);
                file.Write((short)16); file.Write(0x61746164); file.Write(rate * 2);
                for (int i = 0; i < rate; i++) file.Write((short)0);
            }
        }

        static void Decode(string path, double expected = 1.0)
        {
            var audio = new MediaPlayer { IsMuted = true, Volume = 0 };
            bool ready = false, ended = false;
            double elapsed = 0;
            Exception error = null;
            audio.MediaOpened += (s,e) => { ready = true; audio.Play(); };
            audio.MediaFailed += (s,e) => error = e.ErrorException;
            audio.MediaEnded += (s,e) => ended = true;
            try
            {
                audio.Open(new Uri(path));
                var watch = Stopwatch.StartNew();
                while (watch.ElapsedMilliseconds < 8000 && error == null)
                {
                    Application.DoEvents(); Thread.Sleep(10);
                    elapsed = Math.Max(elapsed, audio.Position.TotalSeconds);
                    if (ended || (ready && audio.NaturalDuration.HasTimeSpan && elapsed > 0.1)) break;
                }
                if (error != null) throw error;
                double length = audio.NaturalDuration.HasTimeSpan ? audio.NaturalDuration.TimeSpan.TotalSeconds : elapsed;
                Check(ready && Math.Abs(length - expected) < 0.15 && elapsed > 0.1, "muted media decoding " + Path.GetExtension(path) +
                    " duration=" + audio.NaturalDuration + ", position=" + elapsed);
            }
            finally { audio.Close(); }
        }

        public static int Run()
        {
            string root = Path.Combine(Path.GetTempPath(), "SwiftTune-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(root);
            try
            {
                string folder = Path.Combine(root, "音乐"), sync = Path.Combine(root, "copy");
                Directory.CreateDirectory(folder); Directory.CreateDirectory(sync);
                string wav = Path.Combine(folder, "Artist - Song.wav");
                Wave(wav);
                // Hosted runners have no playback endpoint. Validate the entire PCM fixture there.
                // Desktop builds and downloaded release tests also exercise MediaPlayer playback.
                if (Environment.GetEnvironmentVariable("GITHUB_ACTIONS") == "true")
                {
                    using (var input = new BinaryReader(File.OpenRead(wav)))
                    {
                        Check(input.ReadInt32() == 0x46464952 && input.ReadInt32() == 44136, "RIFF length");
                        Check(input.ReadInt32() == 0x45564157 && input.ReadInt32() == 0x20746d66, "WAVE format");
                        Check(input.ReadInt32() == 16 && input.ReadInt16() == 1 && input.ReadInt16() == 1, "mono PCM");
                        Check(input.ReadInt32() == 22050 && input.ReadInt32() == 44100, "sample rate");
                        Check(input.ReadInt16() == 2 && input.ReadInt16() == 16, "sample width");
                        Check(input.ReadInt32() == 0x61746164 && input.ReadInt32() == 44100, "payload length");
                        for (int i=0; i<22050; i++) Check(input.ReadInt16() == 0, "silent frame");
                        Check(input.BaseStream.Position == input.BaseStream.Length, "end of wave");
                    }
                }
                else Decode(wav);
                if (File.Exists(AudioImport.Local("yt-dlp.exe"))) AudioImport.CheckDownloader(root);
                if (File.Exists(AudioImport.Local("ffmpeg.exe")))
                {
                    Song slice = AudioImport.Slice(new Row { Start = "0:00.1", End = "0:00.7", Title = "切片", Artist = "Test" },
                        1, wav, root, CancellationToken.None);
                    Decode(slice.Path, 0.6);
                    File.Delete(slice.Path);
                }
                string lrc = "[offset:-50]\n[00:00.25][00:00.60]歌词";
                File.WriteAllText(Path.ChangeExtension(wav, ".lrc"), lrc);
                var lyrics = Lyric.Parse(lrc);
                Check(lyrics.Count == 2 && Math.Abs(lyrics[0].Time - .2) < .001, "lyrics");
                var db = new Library();
                int skipped;
                db.Songs = Library.Scan(new [] { root, folder }, db.KnownPaths(), out skipped);
                Check(db.Songs.Count == 1 && db.Songs[0].Artist == "Artist", "metadata scan");
                var rows = Tracklist.Parse("00:00 Artist - Song\n1:23-2:50 乐队《下一首》\n3. 新歌");
                Tracklist.MatchRows(rows, db.Songs);
                Check(rows.Count == 3 && rows[0].FilePath == wav && rows[0].End == "1:23" && rows[1].Title == "下一首", "tracklist");
                var pages = Tracklist.Decode("{\"code\":0,\"data\":{\"pages\":[{\"part\":\"P1\",\"page\":1,\"duration\":120},{\"part\":\"P2\",\"page\":2,\"duration\":80}]}}", "BV0123456789");
                Check(pages.Count == 2 && pages[1].Source.EndsWith("?p=2"), "multi-page video");
                string copy = Library.CopyTo(db.Songs[0], sync);
                Check(File.ReadAllText(Path.ChangeExtension(copy, ".lrc")) == lrc && Library.CopyTo(db.Songs[0], sync) == copy, "copy and dedup");
                File.WriteAllText(copy, "existing");
                Check(Library.CopyTo(db.Songs[0], sync) != copy && File.ReadAllText(copy) == "existing", "conflict");
                db.Queue.Add(wav);
                string path = Path.Combine(root, "state.json");
                db.Save(path); db.Save(path);
                db = Library.Load(path);
                Check(db.Resolve(db.Queue).Single().Title == "Song", "persistent queue");
                return 0;
            }
            finally { Directory.Delete(root, true); }
        }
    }
}
