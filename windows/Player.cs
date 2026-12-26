using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using System.Windows.Forms;
using System.Windows.Media;
using Color = System.Drawing.Color;
using FontFamily = System.Drawing.FontFamily;

namespace SwiftTune
{
    internal static class Program
    {
        [STAThread]
        static int Main(string[] args)
        {
            try
            {
                if (args.Contains("--self-test")) return Tests.Run();
                return ToolBridge.Run(args, () => new Player());
            }
            catch (Exception ex) { Console.Error.WriteLine(ex); return 1; }
        }
    }

    internal sealed partial class Player : Form
    {
        readonly string file = Path.Combine(ToolBridge.DataDir, "library.json");
        readonly Library library;
        readonly MediaPlayer player = new MediaPlayer();
        readonly ListBox songs = new ListBox { BorderStyle = BorderStyle.None, IntegralHeight = false, SelectionMode = SelectionMode.MultiExtended };
        readonly ListBox navigation = new ListBox { IntegralHeight = false, BorderStyle = BorderStyle.None };
        readonly ListBox lyrics = new ListBox { IntegralHeight = false, BorderStyle = BorderStyle.None };
        readonly TextBox search = new TextBox();
        readonly Label info = new Label { AutoEllipsis = true, TextAlign = ContentAlignment.MiddleLeft, UseMnemonic = false };
        readonly Label current = new Label { Text = "尚未播放", TextAlign = ContentAlignment.MiddleLeft, AutoEllipsis = true, UseMnemonic = false };
        readonly Label position = new Label { TextAlign = ContentAlignment.MiddleCenter };
        readonly MusicSlider seek = new MusicSlider { Maximum = 10000, AccessibleName = "播放进度" };
        readonly MusicSlider volume = new MusicSlider { Maximum = 100, AccessibleName = "音量" };
        readonly ComboBox mode = new DeskCombo { DropDownStyle = ComboBoxStyle.DropDownList };
        readonly Timer clock = new Timer { Interval = 200 };
        readonly Random random = new Random();
        readonly Queue<Song> pending = new Queue<Song>();
        readonly Panel bar = new Panel();
        DeskButton toggle;
        List<Song> shown = new List<Song>();
        Song playing;
        bool active, scanning, copying, exitPending;
        int lyricIndex = -1;
        public static string Filter { get { return "音频|" + String.Join(";", Library.Extensions.Select(e => "*" + e)); } }

        public Player()
        {
            library = Library.Load(file);
            Ui.Setup(this, "SwiftTune  ·  本地音乐", 1140, 690, 888, 514);
            DoubleBuffered = true;
            AllowDrop = true;
            search.TextChanged += (s,e) => RefreshSongs();
            navigation.SelectedIndexChanged += (s,e) => { if (navigation.SelectedIndex >= 0) { search.Clear(); RefreshSongs(); } };
            var navMenu = new ContextMenuStrip();
            navMenu.Items.Add("删除选中歌单", null, (s,e) => {
                var selected = navigation.SelectedItem as Playlist;
                if (selected == null || MessageBox.Show(this, "删除歌单？原始音频将保留。", Text, MessageBoxButtons.YesNo) != DialogResult.Yes) return;
                library.Playlists.Remove(selected); Populate(null); Save();
            });
            navigation.ContextMenuStrip = navMenu;
            Desk.Apply(navMenu);
            songs.DoubleClick += (s,e) => PlaySelected();
            var menu = new ContextMenuStrip();
            songs.ContextMenuStrip = menu;
            Desk.Apply(menu);
            menu.Opening += (s,e) => {
                menu.Items.Clear();
                var selection = Selected();
                if (selection.Length == 0) { e.Cancel = true; return; }
                menu.Items.Add("播放", null, (a,b) => PlaySelected());
                menu.Items.Add("下一首播放", null, (a,b) => Enqueue(selection, true));
                menu.Items.Add("加入队列", null, (a,b) => Enqueue(selection, false));
                var add = new ToolStripMenuItem("加入歌单");
                foreach (var pl in library.Playlists) add.DropDownItems.Add(pl.Name, null, (a,b) => {
                    foreach (var song in selection) if (!pl.Tracks.Contains(song.Path)) pl.Tracks.Add(song.Path);
                    RefreshSongs(); Save();
                });
                Desk.Apply(add.DropDown);
                menu.Items.Add(add);
                menu.Items.Add("同步到坚果云目录", null, (a,b) => Copy(selection));
                menu.Items.Add("在文件夹中显示", null, (a,b) => {
                    string path = selection[0].Location();
                    if (path != null) Process.Start("explorer.exe", "/select,\"" + path + "\"");
                });
                menu.Items.Add("从当前列表移除", null, (a,b) => RemoveSelected());
            };
            lyrics.DoubleClick += (s,e) => {
                var line = lyrics.SelectedItem as Lyric;
                if (line != null && playing != null) player.Position = TimeSpan.FromSeconds(line.Time);
            };
            lyrics.Items.Add("双击歌曲开始播放");
            mode.Items.AddRange(new [] { "顺序播放", "列表循环", "单曲循环", "随机播放" });
            mode.SelectedIndex = library.Mode;
            mode.SelectedIndexChanged += (s,e) => { library.Mode = mode.SelectedIndex; Save(); };
            volume.Value = library.Volume;
            volume.Scroll += (s,e) => { library.Volume = volume.Value; player.Volume = library.Volume / 100.0; };

            seek.Scroll += (s,e) => {
                if (Duration() > 0) player.Position = TimeSpan.FromSeconds(Duration() * seek.Value / seek.Maximum);
            };
            BuildWindow();
            player.Volume = library.Volume / 100.0;
            player.MediaEnded += (s,e) => Step(1, true);
            player.MediaFailed += (s,e) => Stop("解码失败，请检查文件或系统媒体组件。");
            clock.Tick += (s,e) => {
                UpdateTime();
                if (active && ToolBridge.Popup != null && ToolBridge.Popup.Visible) ToolBridge.Popup.Invalidate();
            };
            clock.Start();
            DragEnter += (s,e) => { if (e.Data.GetDataPresent(DataFormats.FileDrop)) e.Effect = DragDropEffects.Copy; };
            DragDrop += (s,e) => Scan((string[])e.Data.GetData(DataFormats.FileDrop), true);
            ToolBridge.Status = () => library.Songs.Count + " 首" + (active ? "  ·  播放中" : "  ·  待播");
            ToolBridge.Action = cmd => { if (cmd == "playpause") Toggle(); if (cmd == "next") Step(1, false); };
            ToolBridge.PaintTray = PaintTray;
            Populate(null);
        }

        void Save()
        {
            if (ToolBridge.Smoke) return;
            try { library.Save(file); }
            catch (Exception ex) { info.Text = "保存失败 · " + ex.Message; }
        }

        void Populate(Playlist selected)
        {
            navigation.Items.Clear();
            navigation.Items.AddRange(new [] { "  全部歌曲", "  播放队列" });
            foreach (var pl in library.Playlists) navigation.Items.Add(pl);
            navigation.SelectedIndex = selected == null ? 0 : navigation.Items.IndexOf(selected);
        }

        void RefreshSongs()
        {
            var selected = navigation.SelectedItem as Playlist;
            IEnumerable<Song> entries = selected != null ? library.Resolve(selected.Tracks) :
                navigation.SelectedIndex == 1 ? library.Resolve(library.Queue) : library.Songs;
            string q = search.Text.Trim();
            shown = entries.Where(t => q.Length == 0 || (t.Label() + " " + t.Album).IndexOf(q, StringComparison.OrdinalIgnoreCase) >= 0).ToList();
            songs.BeginUpdate();
            songs.Items.Clear();
            songs.Items.AddRange(shown.Select(t => (object)t.Label()).ToArray());
            songs.EndUpdate();
            songs.Visible = shown.Count > 0;
            info.Text = shown.Count == 0 ? "" : shown.Count + " 首  ·  双击播放   /   右键管理歌曲";
            RefreshLibraryView();
        }

        Song[] Selected() { return songs.SelectedIndices.Cast<int>().Select(i => shown[i]).ToArray(); }

        void RemoveSelected()
        {
            var remove = Selected();
            var pl = navigation.SelectedItem as Playlist;
            if (pl != null) pl.Tracks.RemoveAll(id => remove.Any(t => t.Path == id));
            else if (navigation.SelectedIndex == 1)
            {
                if (search.Text.Trim() != "") { info.Text = "请先清空搜索再编辑播放队列。"; return; }
                foreach (int i in songs.SelectedIndices.Cast<int>().OrderByDescending(i => i))
                {
                    if (i <= library.Index) library.Index--;
                    library.Queue.RemoveAt(i);
                }
            }
            else
            {
                if (MessageBox.Show(this, "从曲库、歌单及队列移除？保留原始音频文件。", Text,
                    MessageBoxButtons.YesNo) != DialogResult.Yes) return;
                foreach (var song in remove)
                {
                    library.Songs.Remove(song);
                    library.Queue.RemoveAll(path => path == song.Path);
                    foreach (var list in library.Playlists) list.Tracks.RemoveAll(path => path == song.Path);
                }
                library.Index = playing == null ? -1 : library.Queue.IndexOf(playing.Path);
            }
            RefreshSongs(); Save();
        }

        void Enqueue(Song[] tracks, bool next)
        {
            int insert = next ? Math.Min(library.Queue.Count, Math.Max(0, library.Index + 1)) : library.Queue.Count;
            library.Queue.InsertRange(insert, tracks.Select(t => t.Path));
            if (navigation.SelectedIndex == 1) RefreshSongs();
            info.Text = tracks.Length + " 首已加入播放队列"; Save();
        }

        void PlaySelected()
        {
            if (songs.SelectedIndices.Count == 0) return;
            library.Queue = shown.Select(t => t.Path).ToList();
            library.Index = songs.SelectedIndices[0]; Start();
        }

        void Toggle()
        {
            if (playing == null)
            {
                if (songs.SelectedIndices.Count != 0) { PlaySelected(); return; }
                if (library.Queue.Count == 0) library.Queue = shown.Select(t => t.Path).ToList();
                if (library.Index < 0 || library.Index >= library.Queue.Count) library.Index = 0;
                Start(); return;
            }
            if (active) player.Pause(); else player.Play();
            active = !active; toggle.Text = active ? "暂停" : "播放";
        }

        void Step(int step, bool ended)
        {
            if (library.Queue.Count == 0) { if (ended) Stop("队列为空"); else Toggle(); return; }
            int next = library.Index + step;
            if (ended && library.Mode == 2) next = library.Index;
            if (library.Mode == 3 && library.Queue.Count > 1)
                next = (library.Index + random.Next(1, library.Queue.Count)) % library.Queue.Count;
            if (ended && library.Mode == 0 && next >= library.Queue.Count)
            {
                library.Index = 0; Stop("播放结束"); Save(); return;
            }
            library.Index = (next + library.Queue.Count) % library.Queue.Count;
            Start();
        }

        void Start()
        {
            if (library.Index < 0 || library.Index >= library.Queue.Count) return;
            player.Close();
            playing = library.Songs.FirstOrDefault(t => t.Path == library.Queue[library.Index]);
            string path = playing == null ? null : playing.Location();
            if (path == null) { Stop("歌曲不可用，检查存储设备后重新播放。"); return; }
            current.Text = playing.Title;
            navigation.Invalidate(); songs.Invalidate(); now.Invalidate();
            seek.Value = 0;
            lyricIndex = -1; lyrics.Items.Clear();
            try
            {
                string sidecar = Path.ChangeExtension(path, ".lrc");
                if (File.Exists(sidecar) && new FileInfo(sidecar).Length <= 4 * 1024 * 1024)
                    lyrics.Items.AddRange(Lyric.Parse(File.ReadAllText(sidecar)).ToArray());
            }
            catch (Exception) { lyrics.Items.Add("  无法读取歌词"); }
            if (lyrics.Items.Count == 0) lyrics.Items.Add("  未找到同名 .lrc 歌词");
            active = true; toggle.Text = "暂停";
            player.Open(new Uri(path)); player.Play();
            Save();
        }

        void Stop(string reason)
        {
            player.Close(); playing = null; active = false;
            toggle.Text = "播放"; current.Text = "尚未播放"; info.Text = reason;
            seek.Value = 0; position.Text = ""; lyrics.Items.Clear();
            now.Invalidate(); songs.Invalidate();
        }

        double Duration()
        {
            return player.NaturalDuration.HasTimeSpan ? player.NaturalDuration.TimeSpan.TotalSeconds : playing == null ? 0 : playing.Duration;
        }

        void UpdateTime()
        {
            if (playing == null) return;
            double total = Duration(), elapsed = player.Position.TotalSeconds;
            if (!seek.Capture && total > 0) seek.Value = Math.Min(seek.Maximum, Math.Max(0, (int)(elapsed * seek.Maximum / total)));
            position.Text = Tracklist.Format(elapsed) + " / " + (total > 0 ? Tracklist.Format(total) : "—");
            if (lyrics.Items.Count == 0 || !(lyrics.Items[0] is Lyric)) return;
            int lo = 0, hi = lyrics.Items.Count;
            while (lo < hi)
            {
                int mid = (lo + hi) / 2;
                if (((Lyric)lyrics.Items[mid]).Time <= elapsed) lo = mid + 1; else hi = mid;
            }
            if (lyricIndex != lo - 1) lyrics.SelectedIndex = lyricIndex = lo - 1;
        }

        void Folder()
        {
            using (var d = new FolderBrowserDialog { Description = "选择音乐文件夹" })
            {
                if (d.ShowDialog(this) != DialogResult.OK) return;
                if (!library.Roots.Contains(d.SelectedPath)) library.Roots.Add(d.SelectedPath);
                Scan(new [] { d.SelectedPath }, false);
            }
        }

        void Files()
        {
            using (var d = new OpenFileDialog { Filter = Filter, Multiselect = true })
                if (d.ShowDialog(this) == DialogResult.OK) Scan(d.FileNames, true);
        }

        async void Scan(string[] paths, bool individual)
        {
            if (scanning) return;
            scanning = true; bar.Enabled = false;
            info.Text = "正在读取曲库…";
            try
            {
                var known = library.KnownPaths();
                int skipped = 0;
                var added = await Task.Run(() => Library.Scan(paths, known, out skipped));
                if (IsDisposed) return;
                library.Songs.AddRange(added);
                Populate(null);
                info.Text = "新添 " + added.Count + " 首，无法访问 " + skipped + " 项。";
                Save();
                if (individual && library.AutoCopy) Copy(added.Where(t => paths.Contains(t.Path)));
            }
            catch (Exception e) { info.Text = e.Message; }
            finally { if (!IsDisposed) { bar.Enabled = true; scanning = false; } }
        }

        void NewList()
        {
            using (var d = PlaylistWindow()) d.ShowDialog(this);
        }

        void Work()
        {
            if (scanning) return;
            using (var w = new Workbench(library))
            {
                w.ShowDialog(this); Populate(w.Result); Save();
                if (library.AutoCopy) Copy(w.Imported);
            }
        }

        void Sync()
        {
            using (var d = SettingsWindow()) d.ShowDialog(this);
        }

        async void Copy(IEnumerable<Song> items)
        {
            if (library.SyncFolder == null) { Sync(); if (library.SyncFolder == null) return; }
            foreach (var song in items) pending.Enqueue(song);
            if (copying) return;
            copying = true;
            int success = 0, errors = 0;
            while (pending.Count > 0)
            {
                Song item = pending.Dequeue();
                string target = library.SyncFolder;
                try
                {
                    string dest = await Task.Run(() => Library.CopyTo(item, target));
                    if (!item.Copies.Contains(dest) && dest != item.Path) item.Copies.Add(dest);
                    success++;
                }
                catch (Exception) { errors++; }
            }
            copying = false; Save();
            info.Text = "同步完成 " + success + " 首 · 失败 " + errors + " 首";
            if (exitPending) ToolBridge.Quit();
        }

        protected override bool ProcessCmdKey(ref Message msg, Keys key)
        {
            if (key == (Keys.Control | Keys.F)) { search.Focus(); search.SelectAll(); return true; }
            if (key == (Keys.Control | Keys.O) && !scanning) { Folder(); return true; }
            if (key == (Keys.Control | Keys.I)) { Work(); return true; }
            if (key == (Keys.Control | Keys.L)) { ToggleLyrics(); return true; }
            if (key == Keys.Enter && songs.Focused) { PlaySelected(); return true; }
            if (!search.Focused)
            {
                if (key == Keys.Space) { Toggle(); return true; }
                if (key == (Keys.Control | Keys.Left)) { Step(-1, false); return true; }
                if (key == (Keys.Control | Keys.Right)) { Step(1, false); return true; }
            }
            return base.ProcessCmdKey(ref msg, key);
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (copying && ToolBridge.Quitting) { exitPending = true; e.Cancel = true; info.Text = "同步任务结束后退出…"; }
            base.OnFormClosing(e);
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            clock.Dispose(); player.Close(); Save(); base.OnFormClosed(e);
        }
    }
}
