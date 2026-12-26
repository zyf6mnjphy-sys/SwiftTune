using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace SwiftTune
{
    internal sealed class Workbench : Form
    {
        readonly Library library;
        readonly TextBox name = new TextBox { Text = "新歌单" };
        readonly TextBox source = new TextBox();
        readonly TextBox text = new TextBox { Multiline = true, ScrollBars = ScrollBars.Vertical };
        readonly DataGridView grid = new DataGridView { AutoGenerateColumns = false, MultiSelect = false,
            SelectionMode = DataGridViewSelectionMode.FullRowSelect, BorderStyle = BorderStyle.None, AllowUserToAddRows = false };
        readonly Label info = new Label { TextAlign = ContentAlignment.MiddleLeft, AutoEllipsis = true };
        readonly DeskCard controls = new DeskCard();
        readonly DeskCard actions = new DeskCard();
        readonly DeskButton cancel = new DeskButton { Text = "取消处理", Visible = false };
        readonly List<Row> rows = new List<Row>();
        CancellationTokenSource active;
        bool closing;
        public Playlist Result;
        public readonly List<Song> Imported = new List<Song>();

        public Workbench(Library sourceLibrary)
        {
            library = sourceLibrary;
            Ui.Setup(this,"SwiftTune  ·  歌单工作台",1090,630,903,525);
            StartPosition = FormStartPosition.CenterParent;
            DoubleBuffered = true;
            var urlBox = Ui.Input(source,"BV 号或视频链接");
            var editor = Ui.Input(text,"歌单文本或补充说明");
            var playlistName = Ui.Input(name,"歌单名称");
            var fetch = Ui.Button("读取视频", async () => await Work(async token => {
                string id = Tracklist.VideoId(source.Text);
                var result = await Task.Run(() => Tracklist.Video(id, token));
                var extra = Tracklist.Parse(text.Text);
                foreach (var row in extra) row.Source = "https://www.bilibili.com/video/" + id;
                result.AddRange(extra);
                ShowRows(result);
            }));
            var parse = Ui.Button("解析文本", () => {
                try { ShowRows(Tracklist.Parse(text.Text)); }
                catch (Exception ex) { info.Text = ex.Message; }
            },true);
            parse.BackColor = Color.FromArgb(196,49,94);
            var example = Ui.Button("填入示例", () => {
                if (text.TextLength>0 && MessageBox.Show(this,"替换已输入的文本？",Text,MessageBoxButtons.YesNo)!=DialogResult.Yes) return;
                text.Text = "00:00  乐队 - 第一首歌\r\n03:45  乐队 - 第二首歌\r\n08:21  乐队 - 第三首歌";
                text.Focus();
            });
            controls.Controls.AddRange(new Control[]{urlBox,editor,fetch,parse,example});
            foreach (var key in new [] { "Start", "End", "Artist", "Title", "FilePath" })
            {
                int i = grid.Columns.Count;
                grid.Columns.Add(new DataGridViewTextBoxColumn {
                    DataPropertyName = key, HeaderText = new [] { "开始", "结束", "歌手", "歌名", "本地文件" }[i],
                    ReadOnly = key == "FilePath", AutoSizeMode = DataGridViewAutoSizeColumnMode.Fill,
                    FillWeight = new [] { 11, 11, 17, 24, 37 }[i], SortMode = DataGridViewColumnSortMode.NotSortable
                });
            }
            grid.RowTemplate.Height = Ui.Px(38);
            grid.ColumnHeadersHeight = Ui.Px(36);
            grid.ColumnHeadersHeightSizeMode = DataGridViewColumnHeadersHeightSizeMode.DisableResizing;
            grid.RowHeadersVisible = false;
            grid.CellBorderStyle = DataGridViewCellBorderStyle.SingleHorizontal;
            grid.ColumnHeadersBorderStyle = DataGridViewHeaderBorderStyle.None;
            grid.DefaultCellStyle.Padding = new Padding(Ui.Px(4),0,Ui.Px(4),0);
            var items = new BindingList<Row>(rows);
            grid.DataSource = items;
            items.ListChanged += (s,e) => {
                if (e.ListChangedType == ListChangedType.ItemDeleted) Counts();
            };
            var match = Ui.Button("匹配本地", () => { grid.EndEdit(); Tracklist.MatchRows(rows, library.Songs); Counts(); });
            var attach = Ui.Button("关联文件", Attach);
            var slice = Ui.Button("切分补齐", Slice);
            var done = Ui.Button("生成歌单", Finish,true);
            done.BackColor = Color.FromArgb(196,49,94);
            actions.Controls.AddRange(new Control[] { grid, playlistName, match, attach, slice, done });
            cancel.Click += (s,e) => { if (active != null) active.Cancel(); };
            info.ForeColor = Desk.Muted;
            info.Font = Desk.Font(Ui.Px(12));
            info.Text = "时间轴会自动推算结束时间。歌曲可关联本地文件，按 Delete 移除选中行。";
            Controls.AddRange(new Control[] { controls, actions, info, cancel });
            Ui.Arrange(this, () => {
                int w=Ui.W(this),h=Ui.H(this);
                Ui.At(controls,18,78,319,h-136);
                Ui.At(actions,350,78,w-368,h-136);
                Ui.At(info,21,h-51,w-151,39);
                Ui.At(cancel,w-124,h-50,106,35);
            });
            Ui.Arrange(controls, () => {
                int h=Ui.H(controls);
                Ui.At(urlBox,15,51,289,36);
                Ui.At(fetch,15,97,289,35);
                Ui.At(editor,15,212,289,h-278);
                Ui.At(example,15,h-51,114,36);
                Ui.At(parse,139,h-51,165,36);
            });
            Ui.Arrange(actions, () => {
                int w=Ui.W(actions),h=Ui.H(actions);
                Ui.At(match,w-309,13,91,33);
                Ui.At(attach,w-209,13,91,33);
                Ui.At(slice,w-109,13,93,33);
                Ui.At(grid,14,61,w-28,h-133);
                Ui.At(playlistName,76,h-53,w-221,37);
                Ui.At(done,w-133,h-53,117,37);
            });
            Ui.Paint(this,(g,w,h) => {
                Desk.Logo(g,19,17,40);
                Desk.Text(g,"歌单工作台",72,10,295,31,20,Desk.Ink,true);
                Desk.Text(g,"解析视频简介或歌单，优先使用曲库中的音乐",73,39,w-100,22,12,Desk.Muted);
            });
            Ui.Paint(controls,(g,w,h) => {
                Desk.Text(g,"B 站视频链接或 BV 号",16,11,285,32,14,Desk.Ink,true);
                Desk.Box(g,16,148,w-32,1,1,Desk.Rim);
                Desk.Text(g,"歌单文本",16,158,285,26,14,Desk.Ink,true);
                Desk.Text(g,"支持编号列表、时间轴和补充视频简介",16,184,286,21,12,Desk.Muted);
            });
            Ui.Paint(actions,DrawWorkspace);
            grid.Visible = false;
            Desk.Apply(this);
            grid.BackgroundColor=Desk.Card;
            grid.DefaultCellStyle.SelectionBackColor=Color.FromArgb(92,54,76);
            grid.DefaultCellStyle.Font=Desk.Font(Ui.Px(12));
            FormClosing += (s,e) => {
                if (active != null)
                {
                    active.Cancel(); closing = true; e.Cancel = true;
                }
            };
        }

        void DrawWorkspace(Graphics g, int w, int h)
        {
            Desk.Text(g, "歌曲  " + rows.Count, 16, 13, w-337, 34, 16, Desk.Ink, true);
            Desk.Box(g,16,h-67,w-32,1,1,Desk.Rim);
            Desk.Text(g, "歌单名", 16, h-53, 56, 37, 13, Desk.Muted);
            if (rows.Count > 0) return;
            int y = h/2-73;
            int[] heights = {6,13,8,21,27,19,12,20,31,20,10,14,6};
            for (int i=0; i<heights.Length; i++)
            {
                int v=heights[i];
                Desk.Box(g,w/2+(i-6)*9-2,y+30-v,5,2*v,2,Color.FromArgb(255,131,160));
            }
            Desk.Text(g,"从一份歌单开始",0,y+75,w,31,17,Desk.Ink,true,1);
            Desk.Text(g,"粘贴视频链接，或在左侧填入示例试试文本解析",8,y+108,w-16,25,13,Desk.Muted,false,1);
        }

        void Counts()
        {
            grid.Visible = rows.Count != 0;
            actions.Invalidate();
            grid.Refresh();
            info.Text = String.Format("{0} 首 · 已关联 {1} 首 · 缺少开始时间的歌曲可手动关联文件。", rows.Count, rows.Count(r => r.FilePath != null));
        }

        void ShowRows(List<Row> result)
        {
            grid.EndEdit();
            rows.Clear(); rows.AddRange(result);
            Tracklist.MatchRows(rows, library.Songs);
            ((BindingList<Row>)grid.DataSource).ResetBindings();
            Counts();
        }

        async Task Work(Func<CancellationToken,Task> run)
        {
            if (active != null) return;
            active = new CancellationTokenSource();
            controls.Enabled = actions.Enabled = text.Enabled = grid.Enabled = false;
            cancel.Visible = true;
            info.Text = "处理中…";
            try { await run(active.Token); }
            catch (Exception ex) { info.Text = active.IsCancellationRequested ? "已取消，已处理的文件仍保留。" : ex.Message; }
            finally
            {
                active.Dispose(); active = null;
                controls.Enabled = actions.Enabled = text.Enabled = grid.Enabled = true;
                cancel.Visible = false;
                if (closing) Close();
            }
        }

        void Attach()
        {
            if (grid.CurrentRow == null) return;
            var row = (Row)grid.CurrentRow.DataBoundItem;
            using (var d = new OpenFileDialog { Filter = Player.Filter })
            {
                if (d.ShowDialog(this) != DialogResult.OK) return;
                var song = library.Songs.FirstOrDefault(t => String.Equals(t.Path, d.FileName, StringComparison.OrdinalIgnoreCase));
                if (song == null)
                {
                    song = new Song { Path = d.FileName, Artist = row.Artist, Title = String.IsNullOrWhiteSpace(row.Title) ?
                        Path.GetFileNameWithoutExtension(d.FileName) : row.Title };
                    library.Songs.Add(song);
                    Imported.Add(song);
                }
                row.FilePath = song.Path;
                Counts();
            }
        }

        async void Slice()
        {
            grid.EndEdit();
            var missing = rows.Where(r => r.FilePath == null && !String.IsNullOrWhiteSpace(r.Start)).ToList();
            if (missing.Count == 0) { info.Text = "没有包含开始时间且未关联的歌曲。"; return; }
            string local = null;
            if (missing.Any(r => r.Source == null))
            {
                using (var d = new OpenFileDialog { Title = "为文本时间轴选择本地音频", Filter = Player.Filter })
                {
                    if (d.ShowDialog(this) != DialogResult.OK) return;
                    local = d.FileName;
                }
            }
            string output = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyMusic), "SwiftTune", Library.SafeName(name.Text));
            string consent = (missing.Any(r => r.Source != null) ? "将用 yt-dlp 获取公开的 B 站音频，请确认有权使用。\n" : "") +
                "使用 FFmpeg 切分 " + missing.Count + " 首歌曲并保存到\n" + output + "\n继续吗？";
            if (MessageBox.Show(this, consent, Text, MessageBoxButtons.YesNo) != DialogResult.Yes) return;
            await Work(async token => {
                var files = new Dictionary<string,string>();
                string cache = Path.Combine(Path.GetTempPath(), "SwiftTune-" + Guid.NewGuid().ToString("N"));
                Directory.CreateDirectory(output);
                Directory.CreateDirectory(cache);
                try
                {
                    foreach (var row in missing)
                    {
                        token.ThrowIfCancellationRequested();
                        if (String.IsNullOrWhiteSpace(row.Title)) throw new FormatException("请填写歌名");
                        info.Text = "正在处理  " + row.Title;
                        string audio = local;
                        if (row.Source != null)
                        {
                            if (!files.TryGetValue(row.Source, out audio))
                                files[row.Source] = audio = await Task.Run(() => AudioImport.Fetch(row.Source, cache, token));
                        }
                        int i = rows.IndexOf(row) + 1;
                        var song = await Task.Run(() => AudioImport.Slice(row, i, audio, output, token));
                        row.FilePath = song.Path;
                        library.Songs.Add(song); Imported.Add(song);
                        grid.Refresh();
                    }
                    Counts();
                }
                finally { Directory.Delete(cache, true); }
            });
        }

        void Finish()
        {
            grid.EndEdit();
            var paths = rows.Where(r => r.FilePath != null).Select(r => r.FilePath).ToList();
            if (name.Text.Trim() == "" || paths.Count == 0) { info.Text = "请先填写歌单名并关联至少一首歌曲。"; return; }
            if (paths.Count != rows.Count && MessageBox.Show(this, "仅保留已关联的 " + paths.Count + " 首歌曲？", Text,
                MessageBoxButtons.YesNo) != DialogResult.Yes) return;
            Result = new Playlist { Name = name.Text.Trim(), Tracks = paths };
            library.Playlists.Add(Result);
            Close();
        }
    }
}
