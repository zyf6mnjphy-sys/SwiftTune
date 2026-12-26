using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Linq;
using System.Windows.Forms;

namespace SwiftTune
{
    internal sealed partial class Player
    {
        readonly DeskCard sidebar = new DeskCard(), collection = new DeskCard(), inspector = new DeskCard(), now = new DeskCard();
        DeskButton lyricButton;
        bool showLyrics = true;
        Action arrangeMusic;

        static DeskButton MainButton(string title, Action run)
        {
            var b = Ui.Button(title, run, true);
            b.BackColor = Color.FromArgb(196,49,94);
            return b;
        }

        void BuildWindow()
        {
            var settings = Ui.Button("曲库设置", Sync);
            var files = Ui.Button("添加歌曲", Files);
            var folder = MainButton("添加文件夹", Folder);
            var refresh = Ui.Button("重新扫描", () => { if (library.Roots.Count > 0) Scan(library.Roots.ToArray(), false); else Folder(); });
            var work = Ui.Button("歌单工作台", Work);
            var addList = Ui.Button("＋  新建歌单", NewList);
            var input = Ui.Input(search, "搜索歌曲、歌手或专辑");
            var clear = Ui.Button("清空", () => { search.Clear(); search.Focus(); });
            bar.Controls.AddRange(new Control[] { input, clear, files, folder, settings });
            Ui.Paint(bar, (g,w,h) => {
                Desk.Logo(g, 0, 10, 39);
                Desk.Text(g, "SwiftTune", 50, 6, 145, 44, 21, Desk.Ink, true);
                Desk.Text(g, "搜索", 208, 9, 41, 38, 13, Desk.Muted);
            });
            Ui.Arrange(bar, () => {
                int w = Ui.W(bar);
                Ui.At(input, 249, 11, w-645, 36);
                Ui.At(clear, w-389, 11, 57, 36);
                Ui.At(files, w-316, 11, 90, 36);
                Ui.At(folder, w-217, 11, 110, 36);
                Ui.At(settings, w-98, 11, 98, 36);
            });

            sidebar.Controls.AddRange(new Control[] { navigation, addList, work, refresh });
            Ui.Paint(sidebar, (g,w,h) => {
                Desk.Text(g, "曲库与歌单", 17, 12, 150, 27, 14, Desk.Muted, true);
                Desk.Box(g,16,h-155,w-32,1,1,Desk.Rim);
            });
            Ui.Arrange(sidebar, () => {
                int h = Ui.H(sidebar);
                Ui.At(navigation, 9, 45, 170, h-210);
                Ui.At(addList, 12, h-141, 164, 36);
                Ui.At(work, 12, h-96, 164, 36);
                Ui.At(refresh, 12, h-51, 164, 36);
            });
            navigation.AccessibleName = "曲库与歌单";
            navigation.MouseDown += SelectMenuTarget;
            songs.MouseDown += SelectMenuTarget;
            collection.Controls.Add(songs);
            Ui.Paint(collection, DrawCollection);
            songs.AccessibleName = "歌曲列表";
            info.ForeColor = Desk.Muted;
            info.Font = Desk.Font(Ui.Px(12));
            inspector.Controls.Add(lyrics);
            Ui.Paint(inspector, (g,w,h) => {
                Desk.Text(g, "同步歌词", 16, 11, 168, 29, 15, Desk.Ink, true);
                Desk.Text(g, "双击歌词跳转播放位置", 16, 42, w-30, 21, 12, Desk.Muted);
                Desk.Box(g, 15, 73, w-30, 1, 0, Desk.Rim);
            });
            Ui.Arrange(inspector, () => Ui.At(lyrics, 8, 84, Ui.W(inspector)-16, Ui.H(inspector)-99));
            lyrics.AccessibleName = "同步歌词";

            var previous = Ui.Button("上一首", () => Step(-1, false));
            toggle = MainButton("播放", Toggle);
            var next = Ui.Button("下一首", () => Step(1, false));
            lyricButton = Ui.Button("歌词", ToggleLyrics);
            var mute = Ui.Button(volume.Value == 0 ? "恢复" : "静音", () => SetVolume(volume.Value == 0 ? rememberedVolume : 0));
            volume.ValueChanged += (s,e) => mute.Text = volume.Value == 0 ? "恢复" : "静音";
            mute.AccessibleName = "静音或恢复音量";
            current.Font = Desk.Font(Ui.Px(15),true);
            position.Font = Desk.Font(Ui.Px(12));
            position.ForeColor = Desk.Muted;
            mode.AccessibleName = "播放模式";
            now.Controls.AddRange(new Control[] { previous, toggle, next, lyricButton, mode, seek, volume, current, position, mute });
            Ui.Paint(now, (g,w,h) => {
                var canvas = new TrayPanel(g,false,null,Point.Empty,-1);
                Record(canvas,15,20);
                string artist = playing == null ? "本地音乐" : String.IsNullOrEmpty(playing.Artist) ? "未知歌手" : playing.Artist;
                Desk.Text(g, artist, 89, 49, 148, 25, 12, Desk.Muted);
            });
            Ui.Arrange(now, () => {
                int w = Ui.W(now), mid = (w-61)/2;
                Ui.At(current, 89, 22, Math.Min(215,mid-233), 29);
                Ui.At(previous, mid-132, 13, 76, 36);
                Ui.At(toggle, mid-43, 11, 86, 40);
                Ui.At(next, mid+56, 13, 76, 36);
                Ui.At(seek, 229, 58, w-559, 27);
                Ui.At(position, w-327, 57, 120, 27);
                Ui.At(mode, w-197, 15, 111, 32);
                Ui.At(lyricButton, w-78, 13, 63, 34);
                Ui.At(mute, w-197, 57, 62, 29);
                Ui.At(volume, w-124, 57, 109, 29);
            });
            Controls.AddRange(new Control[] { bar, sidebar, collection, inspector, now, info });
            arrangeMusic = () => {
                int w = Ui.W(this), h = Ui.H(this);
                bool extra = showLyrics && library.Songs.Count > 0;
                int right = extra ? (w >= 1060 ? 240 : 200) : 0;
                Ui.At(bar, 18, 8, w-36, 61);
                Ui.At(sidebar, 18, 79, 188, h-218);
                Ui.At(collection, 219, 79, w-237-right, h-218);
                Ui.At(inspector, w-right-5, 79, right-13, h-218);
                inspector.Visible = extra;
                lyricButton.ForeColor = showLyrics ? Rose : Desk.Muted;
                Ui.At(info, 222, h-139, w-245, 28);
                Ui.At(now, 18, h-112, w-36, 99);
                Ui.At(songs, 8, 94, Ui.W(collection)-16, Ui.H(collection)-103);
            };
            Ui.Arrange(this, arrangeMusic);
            Desk.Apply(this);
            ListStyle(songs, 45, DrawSong);
            ListStyle(navigation, 40, DrawNavigation);
            ListStyle(lyrics, 35, DrawLine);
        }

        static void SelectMenuTarget(object sender, MouseEventArgs e)
        {
            if (e.Button != MouseButtons.Right) return;
            var list = (ListBox)sender;
            int index = list.IndexFromPoint(e.Location);
            if (index >= 0 && !list.GetSelected(index)) { list.ClearSelected(); list.SelectedIndex = index; }
        }

        void ToggleLyrics()
        {
            showLyrics = !showLyrics;
            arrangeMusic();
        }

        void RefreshLibraryView()
        {
            arrangeMusic();
            navigation.Invalidate();
            collection.Invalidate();
            songs.Invalidate();
        }

        void DrawCollection(Graphics g, int w, int h)
        {
            string title = search.Text.Trim().Length != 0 ? "搜索结果" : navigation.SelectedItem == null ?
                "全部歌曲" : navigation.SelectedItem.ToString().Trim();
            Desk.Text(g, title, 18, 11, w-135, 37, 20, Desk.Ink, true);
            Desk.Text(g, shown.Count + " 首", w-115, 11, 96, 37, 13, Rose, true, 2);
            if (shown.Count != 0)
            {
                Columns(g, w-34, 8, 54, 32, "歌曲", "歌手", "专辑", "格式", true, false);
                Desk.Box(g, 17, 89, w-34, 1, 0, Desk.Rim);
                return;
            }
            int cx = w/2, y = Math.Max(55,(h-133)/2);
            using (var pen = new Pen(Color.FromArgb(115,Rose), 3f) { StartCap=LineCap.Round, EndCap=LineCap.Round })
            {
                int[] lengths = { 3, 5, 8, 15, 9, 22, 7, 13, 6, 4 };
                for (int i=0; i<lengths.Length; i++)
                {
                    int d=lengths[i], x=50+7*i;
                    g.DrawLine(pen,cx+x,y+33-d,cx+x,y+33+d);
                    g.DrawLine(pen,cx-x,y+33-d,cx-x,y+33+d);
                }
            }
            Record(new TrayPanel(g,false,null,Point.Empty,-1),cx-30,y+3);
            bool empty = library.Songs.Count == 0;
            string headline = search.Text.Trim().Length != 0 ? "没有匹配的歌曲" : empty ? "把音乐带进曲库" :
                navigation.SelectedIndex == 1 ? "播放队列为空" : "这张歌单还没有歌曲";
            string tip = search.Text.Trim().Length != 0 ? "试试歌名、歌手或专辑" : empty ? "拖入音频，或点击右上方「添加文件夹」" :
                navigation.SelectedIndex == 1 ? "双击歌曲开始播放，或右键加入队列" : "右键点击曲库中的歌曲，选择「加入歌单」";
            Desk.Text(g, headline, 10, y+80, w-20, 32, 18, Desk.Ink, true, 1);
            Desk.Text(g, tip, 10, y+114, w-20, 26, 13, Desk.Muted, false, 1);
        }

        static void Columns(Graphics g, int w, int x, int y, int h, string title, string artist, string album, string format, bool heading, bool playing)
        {
            int room = w-101;
            int first = room*42/100, second=room*27/100;
            Color detail = heading ? Desk.Muted : Color.FromArgb(201,203,212);
            Desk.Text(g, title, x+12, y, first-8, h, heading ? 12 : 14, heading ? Desk.Muted : playing ? Rose : Desk.Ink, playing);
            Desk.Text(g, artist, x+12+first, y, second-8, h, 12, detail);
            Desk.Text(g, album, x+12+first+second, y, room-first-second, h, 12, detail);
            if (!heading) Desk.Box(g, x+w-73, y+(h-22)/2, 65, 22, 7, Color.FromArgb(26,Rose));
            Desk.Text(g, format, x+w-73, y, 65, h, 12, heading ? Desk.Muted : Rose, false, 1);
        }

        static void ListStyle(ListBox box, int row, Action<Graphics,int,int,int,bool> draw)
        {
            box.DrawMode = DrawMode.OwnerDrawFixed;
            box.BackColor = Desk.Card;
            box.ItemHeight = Ui.Px(row);
            box.DrawItem += (s,e) => {
                if (e.Index<0 || e.Index>=box.Items.Count) return;
                var g=e.Graphics;
                var state=g.Save();
                g.TranslateTransform(e.Bounds.Left,e.Bounds.Top);
                g.ScaleTransform(Ui.Scale, Ui.Scale);
                g.SmoothingMode=SmoothingMode.AntiAlias;
                g.TextRenderingHint=System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
                int w=(int)(e.Bounds.Width/Ui.Scale);
                using (var brush = new SolidBrush(Desk.Card)) g.FillRectangle(brush,0,0,w+1,row+1);
                bool selected=(e.State & DrawItemState.Selected)!=0;
                if (selected) Desk.Box(g,0,2,w,row-4,9,Color.FromArgb(44,Rose));
                draw(g,w,row,e.Index,selected);
                g.Restore(state);
            };
        }

        void DrawSong(Graphics g, int w, int h, int index, bool selected)
        {
            if (index >= shown.Count) return;
            var t=shown[index];
            Columns(g,w,0,0,h,t.Title,t.Artist,t.Album,Path.GetExtension(t.Path).TrimStart('.').ToUpperInvariant(),false,t==playing);
            if (t==playing) Desk.Box(g,2,12,3,21,2,Rose);
        }

        void DrawNavigation(Graphics g, int w, int h, int i, bool selected)
        {
            var item = navigation.Items[i];
            string glyph = i == 0 ? "\uE8D6" : "\uE8FD";
            var canvas = new TrayPanel(g,false,null,Point.Empty,-1);
            Color icon = selected ? Rose : Desk.Muted;
            if (i<2) canvas.Symbol(glyph,7,(h-21)/2,21,icon);
            else
            {
                canvas.Box(10,h/2-6,13,2,1,icon);
                canvas.Box(10,h/2-1,10,2,1,icon);
                canvas.Box(10,h/2+4,7,2,1,icon);
                canvas.Box(19,h/2+3,6,5,3,icon);
                canvas.Box(23,h/2-2,2,8,1,icon);
            }
            Desk.Text(g,item.ToString().Trim(),35,0,w-76,h,13,selected ? Rose : Desk.Ink,selected);
            int size = i==0 ? library.Songs.Count : i==1 ? library.Queue.Count : ((Playlist)item).Tracks.Count;
            Desk.Text(g,size.ToString(),w-42,0,33,h,11,Desk.Muted,false,2);
        }

        void DrawLine(Graphics g, int w, int h, int i, bool selected)
        {
            Desk.Text(g,lyrics.Items[i].ToString().Trim(),8,0,w-16,h,13,selected ? Rose : Desk.Muted,selected,1);
        }
    }

    internal sealed class MusicSlider : Control
    {
        int value;
        public int Maximum { get; set; }
        public int Value
        {
            get { return value; }
            set
            {
                int next = Math.Max(0, Math.Min(Maximum,value));
                if (this.value==next) return;
                this.value=next; Invalidate();
                if (ValueChanged!=null) ValueChanged(this,EventArgs.Empty);
            }
        }
        public event EventHandler Scroll;
        public event EventHandler ValueChanged;
        public MusicSlider() { DoubleBuffered=true; Cursor=Cursors.Hand; TabStop=true; AccessibleRole=AccessibleRole.Slider; }
        void MoveTo(int next)
        {
            Value=next;
            if(Scroll!=null) Scroll(this,EventArgs.Empty);
        }
        void Drag(int x)
        {
            MoveTo((int)Math.Round(Maximum*(x-Ui.Px(6))/(double)Math.Max(1,Width-Ui.Px(12))));
        }
        protected override void OnMouseDown(MouseEventArgs e) { if (e.Button==MouseButtons.Left) { Focus(); Capture=true; Drag(e.X); } }
        protected override void OnMouseMove(MouseEventArgs e) { if(Capture && e.Button==MouseButtons.Left) Drag(e.X); }
        protected override void OnMouseUp(MouseEventArgs e) { Capture=false; }
        protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Invalidate(); }
        protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); Invalidate(); }
        protected override bool ProcessCmdKey(ref Message msg, Keys key)
        {
            if(key==Keys.Left || key==Keys.Right) { MoveTo(Value+(key==Keys.Right ? 1 : -1)*Maximum/50); return true; }
            return base.ProcessCmdKey(ref msg,key);
        }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g=e.Graphics;
            g.ScaleTransform(Ui.Scale,Ui.Scale);
            int w=Ui.W(this)-12, y=Ui.H(this)/2, length=(int)(w*Value/(double)Maximum);
            Desk.Box(g,6,y-2,w,5,3,Desk.Rim);
            Desk.Box(g,6,y-2,length,5,3,Color.FromArgb(255,131,160));
            Desk.Box(g,length,y-6,12,12,6,Focused ? Desk.Accent : Desk.Ink);
        }
    }
}
