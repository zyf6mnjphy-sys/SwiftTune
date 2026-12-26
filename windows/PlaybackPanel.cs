using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Linq;

namespace SwiftTune
{
    internal sealed partial class Player
    {
        static readonly Color Rose = Color.FromArgb(255,131,160);
        int rememberedVolume = 65;

        void PaintTray(TrayPanel p)
        {
            bool available = library.Songs.Count != 0;
            string state = scanning ? "正在扫描" : active ? "播放中" : playing != null ? "已暂停" : available ? "待播放" : "曲库为空";
            int y = ToolPanel.Header(p, state, active ? Rose : TrayPanel.Muted);
            int w = p.Width - 32;
            int index = Math.Max(0, library.Index);
            Song song = playing;
            if (song == null && index < library.Queue.Count)
                song = library.Songs.FirstOrDefault(t => t.Path == library.Queue[index]);
            if (song == null) song = shown.FirstOrDefault() ?? library.Songs.FirstOrDefault();

            bool hot = p.Hit("打开曲库", 16, y, w, 82, ToolBridge.Show);
            p.Box(16, y, w, 82, 13, hot ? TrayPanel.Hover : TrayPanel.Surface);
            Record(p, 27, y+11);
            string title = song != null ? song.Title : "本地音乐";
            string subtitle = song != null ? (String.IsNullOrWhiteSpace(song.Artist) ? "未知歌手" : song.Artist) : "添加歌曲或音乐文件夹";
            p.Text(title, 100, y+7, w-96, 25, 16, TrayPanel.Ink, true);
            p.Text(subtitle, 100, y+31, w-96, 20, 12, TrayPanel.Muted);
            string format = song == null ? "" : Path.GetExtension(song.Path).TrimStart('.').ToUpperInvariant();
            if (format != "")
            {
                p.Box(100, y+55, 45, 17, 5, Color.FromArgb(32, Rose));
                p.Text(format, 100, y+55, 45, 17, 11, Rose, true, 1);
            }
            int label = format != "" ? 153 : 100;
            p.Text(song != null && !String.IsNullOrEmpty(song.Album) ? song.Album : library.Songs.Count + " 首  ·  " + library.Playlists.Count + " 个歌单",
                label, y+52, p.Width-label-28, 22, 11, TrayPanel.Muted);
            y += 94;

            double elapsed = playing == null ? 0 : player.Position.TotalSeconds;
            double total = playing != null ? Duration() : song == null ? 0 : song.Duration;
            if (song != null)
            {
                ToolPanel.Meter(p, 17, y, w-2, total > 0 ? elapsed/total : 0, Rose);
                p.Text(Tracklist.Format(elapsed), 17, y+7, 76, 20, 11, TrayPanel.Muted);
                p.Text(mode.Text, 94, y+7, p.Width-188, 20, 11, TrayPanel.Muted, false, 1);
                p.Text(total > 0 ? Tracklist.Format(total) : "—", p.Width-93, y+7, 76, 20, 11, TrayPanel.Muted, false, 2);
                y += 32;
            }
            if (p.Preview)
            {
                p.Text("播放队列  " + library.Queue.Count + " 首", 16, y, 150, 25, 12, TrayPanel.Ink);
                p.Text("音量  " + volume.Value + "%", 164, y, 128, 25, 12, TrayPanel.Muted, false, 2);
                ToolPanel.Footer(p, y+27);
                return;
            }

            if (song != null)
            {
                p.Button("−10 秒", 16, y+6, 62, 31, playing != null && total > 0 ? (Action)(() => SeekBy(-10)) : null, false);
                Transport(p, 115, y+22, -1);
                Transport(p, 182, y+22, 0);
                Transport(p, 249, y+22, 1);
                p.Button("+10 秒", 286, y+6, 62, 31, playing != null && total > 0 ? (Action)(() => SeekBy(10)) : null, false);
                y += 58;
            }
            else
            {
                bool add = !scanning && p.Hit("添加歌曲", 16, y, 160, 35, () => { ToolBridge.Show(); Files(); });
                p.Box(16, y, 160, 35, 9, add ? Color.FromArgb(214,74,112) : Color.FromArgb(176,49,89));
                p.Text(scanning ? "扫描中…" : "添加歌曲", 16, y, 160, 35, 13, TrayPanel.Ink, true, 1);
                p.Button("添加文件夹", 188, y, 160, 35, scanning ? null : (Action)(() => { ToolBridge.Show(); Folder(); }));
                y += 49;
            }

            p.Rule(16, y, w); y += 9;
            bool mute = p.Hit(volume.Value == 0 ? "恢复音量" : "静音", 16, y, 32, 32, () => SetVolume(volume.Value == 0 ? rememberedVolume : 0), false);
            if (mute) p.Box(16, y, 32, 32, 8, TrayPanel.Hover);
            p.Symbol(volume.Value == 0 ? "\uE74F" : "\uE767", 17, y+1, 30, volume.Value == 0 ? Rose : TrayPanel.Ink);
            ToolPanel.Meter(p, 57, y+13, 151, volume.Value/100.0, Rose);
            p.Text(volume.Value + "%", 213, y, 50, 32, 12, TrayPanel.Ink, false, 1);
            p.Button("−", 270, y, 35, 32, () => SetVolume(volume.Value-5), false);
            p.Button("+", 313, y, 35, 32, () => SetVolume(volume.Value+5), false);
            y += 42;
            for (int i = 0; i < mode.Items.Count; i++)
            {
                int n = i, x = 16 + i*84;
                bool selected = i == mode.SelectedIndex;
                string name = mode.Items[i].ToString();
                bool over = p.Hit(name, x, y, 80, 31, () => mode.SelectedIndex = n, false);
                p.Box(x, y, 80, 31, 8, selected ? Color.FromArgb(41, Rose) : over ? TrayPanel.Hover : TrayPanel.Surface);
                p.Text(name, x, y, 80, 31, 12, selected ? Rose : TrayPanel.Ink, selected, 1);
            }
            y += 44;
            if (library.Queue.Count > 0)
            {
                p.Rule(16, y, w);
                p.Text("播放队列", 16, y+5, 120, 27, 13, TrayPanel.Ink, true);
                bool queueHot = p.Hit("查看完整队列", 217, y+4, 131, 30, () => { ToolBridge.Show(); navigation.SelectedIndex = 1; });
                p.Text("全部 " + library.Queue.Count + " 首  ›", 217, y+4, 131, 30, 12, queueHot ? TrayPanel.Ink : TrayPanel.Accent, false, 2);
                y += 36;
                int start = Math.Max(0, Math.Min(index, library.Queue.Count-3));
                for (int i = start; i < Math.Min(library.Queue.Count, start+3); i++)
                {
                    int n = i;
                    string path = library.Queue[i];
                    Song next = library.Songs.FirstOrDefault(t => t.Path == path);
                    if (next == null) continue;
                    bool over = p.Hit("播放队列第 " + (i+1) + " 首", 16, y, w, 31, () => { library.Index = n; Start(); }, false);
                    if (over) p.Box(16, y, w, 31, 8, TrayPanel.Hover);
                    bool currentSong = i == library.Index && playing == next;
                    p.Text((i + 1).ToString(), 20, y, 38, 31, 12, currentSong ? Rose : TrayPanel.Muted, false, 1);
                    p.Text(next.Label(), 65, y, 242, 31, 12, currentSong ? Rose : TrayPanel.Ink);
                    p.Symbol(currentSong && active ? "\uE767" : "\uE768", 316, y+3, 25, currentSong ? Rose : TrayPanel.Muted);
                    y += 32;
                }
                y += 7;
            }
            p.Button("歌单工作台", 16, y, 160, 32, scanning ? null : (Action)(() => { ToolBridge.Show(); Work(); }));
            p.Button("曲库搜索", 188, y, 160, 32, () => { ToolBridge.Show(); search.Focus(); search.SelectAll(); });
            ToolPanel.Footer(p, y+42, "打开音乐播放器");
        }

        void SetVolume(int value)
        {
            int target = Math.Max(0, Math.Min(100, value));
            if (target == 0 && volume.Value > 0) rememberedVolume = volume.Value;
            volume.Value = library.Volume = target;
            player.Volume = target/100.0;
            Save();
        }

        void SeekBy(double seconds)
        {
            if (playing == null || Duration() <= 0) return;
            player.Position = TimeSpan.FromSeconds(Math.Max(0, Math.Min(Duration(), player.Position.TotalSeconds + seconds)));
        }

        void Transport(TrayPanel p, int cx, int cy, int direction)
        {
            string label = direction < 0 ? "上一首" : direction > 0 ? "下一首" : active ? "暂停" : "播放";
            bool over = p.Hit(label, cx-23, cy-22, 46, 44, () => {
                if (playing == null && library.Queue.Count == 0 && shown.Count == 0) Populate(null);
                if (direction == 0) Toggle(); else Step(direction, false);
            }, false);
            if (direction == 0) p.Box(cx-22, cy-22, 44, 44, 22, over ? Color.FromArgb(252,90,135) : Color.FromArgb(222,60,106));
            else if (over) p.Box(cx-20, cy-20, 40, 40, 20, TrayPanel.Hover);
            if (direction == 0 && active)
            {
                p.Box(cx-7, cy-9, 5, 18, 2, Color.White);
                p.Box(cx+2, cy-9, 5, 18, 2, Color.White);
                return;
            }
            int k = direction == 0 ? 1 : direction;
            int mid = direction == 0 ? cx+2 : cx-k;
            int half = direction == 0 ? 9 : 7;
            p.G.FillPolygon(Brushes.White, new [] {
                new Point(mid-k*(half-2), cy-half), new Point(mid+k*(half-1), cy), new Point(mid-k*(half-2), cy+half)
            });
            if (direction != 0) p.Box(cx+k*7-1, cy-7, 3, 14, 1, Color.White);
        }

        static void Record(TrayPanel p, int x, int y)
        {
            using (var tile = TrayPanel.Round(x, y, 60, 60, 12))
            using (var fill = new LinearGradientBrush(new Rectangle(x, y, 60, 60),
                Color.FromArgb(255,128,118), Color.FromArgb(148,52,146), 55f))
                p.G.FillPath(fill, tile);
            p.Box(x+7, y+7, 46, 46, 23, Color.FromArgb(31,27,42));
            using (var pen = new Pen(Color.FromArgb(74, Color.White), .85f))
            {
                for (int d = 2; d <= 8; d += 3)
                {
                    p.G.DrawArc(pen, x+7+d, y+7+d, 46-d*2, 46-d*2, 194, 66);
                    p.G.DrawArc(pen, x+7+d, y+7+d, 46-d*2, 46-d*2, 14, 66);
                }
            }
            p.Box(x+21, y+21, 18, 18, 9, Rose);
            p.Box(x+28, y+28, 4, 4, 2, Color.FromArgb(31,27,42));
        }
    }
}
