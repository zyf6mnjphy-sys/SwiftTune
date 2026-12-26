using System;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Windows.Forms;

namespace SwiftTune
{
    internal sealed partial class Player
    {
        static Form Dialog(string title, int width, int height)
        {
            var form = new Form { FormBorderStyle = FormBorderStyle.FixedDialog, MaximizeBox = false, MinimizeBox = false, ShowInTaskbar = false };
            Ui.Setup(form,title,width,height,width,height);
            form.StartPosition = FormStartPosition.CenterParent;
            Ui.Paint(form, (g,w,h) => {
                Desk.Logo(g, 20, 17, 34);
                Desk.Text(g, title, 69, 13, w-90, 42, 19, Desk.Ink, true);
            });
            return form;
        }

        static void Confirm(Form d, DeskButton apply)
        {
            var cancel = Ui.Button("取消",d.Close);
            int w=Ui.W(d), h=Ui.H(d);
            d.Controls.AddRange(new Control[]{ cancel,apply });
            Ui.At(cancel,w-220,h-54,89,35);
            Ui.At(apply,w-122,h-54,102,35);
            d.AcceptButton=apply;
            d.CancelButton=cancel;
            Desk.Apply(d);
        }

        Form PlaylistWindow()
        {
            var d = Dialog("新建歌单", 430, 222);
            var name = new TextBox { MaxLength = 100, Font = Desk.Font(Ui.Px(15)) };
            var input = Ui.Input(name, "歌单名称");
            d.Controls.Add(input);
            Ui.At(input, 20, 98, 390, 41);
            Ui.Paint(d, (g,w,h) => Desk.Text(g,"歌单名称",20,64,200,29,13,Desk.Muted));
            var ok = MainButton("创建歌单", () => {
                if (String.IsNullOrWhiteSpace(name.Text)) return;
                var item = new Playlist { Name = name.Text.Trim() };
                library.Playlists.Add(item); Populate(item); Save(); d.Close();
            });
            ok.Enabled = false;
            name.TextChanged += (s,e) => ok.Enabled = !String.IsNullOrWhiteSpace(name.Text);
            Confirm(d,ok);
            return d;
        }

        Form SettingsWindow()
        {
            var d = Dialog("曲库与存储", 588, 532);
            var card = new DeskCard();
            var roots = new ListBox { BorderStyle=BorderStyle.None, IntegralHeight=false, AccessibleName="扫描目录" };
            roots.Items.AddRange(library.Roots.ToArray());
            roots.Visible = roots.Items.Count!=0;
            var add = Ui.Button("添加目录", () => {
                using (var picker = new FolderBrowserDialog { Description="选择音乐文件夹" })
                    if (picker.ShowDialog(d)==DialogResult.OK && !roots.Items.Contains(picker.SelectedPath))
                    {
                        roots.Items.Add(picker.SelectedPath);
                        roots.Visible=true;
                        roots.SelectedItem=picker.SelectedPath;
                    }
            });
            var remove = Ui.Button("移除目录", () => {
                if (roots.SelectedIndex!=-1) roots.Items.RemoveAt(roots.SelectedIndex);
                roots.Visible=roots.Items.Count!=0;
                card.Invalidate();
            });
            remove.Enabled=false;
            roots.SelectedIndexChanged+=(s,e)=>remove.Enabled=roots.SelectedIndex!=-1;
            var sync = new DeskCard();
            string target = library.SyncFolder;
            var auto = new DeskSwitch { Text="自动复制新导入的音乐", Checked=library.AutoCopy, CheckAlign=ContentAlignment.MiddleRight };
            var choose = Ui.Button("选择目录", () => {
                using (var picker = new FolderBrowserDialog { SelectedPath=target ?? "", Description="选择坚果云本地同步目录" })
                    if (picker.ShowDialog(d)==DialogResult.OK) { target=picker.SelectedPath; sync.Invalidate(); }
            });
            card.Controls.AddRange(new Control[] {roots, add, remove});
            sync.Controls.AddRange(new Control[] {auto, choose});
            d.Controls.AddRange(new Control[] {card,sync});
            Ui.At(card, 20, 67, 548, 190);
            Ui.At(roots, 16, 51, 407, 88);
            Ui.At(add, 433, 51, 98, 35);
            Ui.At(remove, 433, 98, 98, 35);
            Ui.Paint(card, (g,w,h) => {
                Desk.Text(g,"音乐文件夹",16,11,190,30,15,Desk.Ink,true);
                if (roots.Items.Count==0)
                {
                    Desk.Box(g,16,51,403,83,9,Desk.Field);
                    Desk.Text(g,"尚未添加音乐文件夹",23,51,389,83,13,Desk.Muted,false,1);
                }
                Desk.Text(g,"移除目录后停止扫描，已收录歌曲和原文件保留。",16,147,516,28,12,Desk.Muted);
            });
            Ui.At(sync,20,269,548,172);
            Ui.At(choose,433,42,98,35);
            Ui.At(auto,16,87,515,32);
            Ui.Paint(sync,(g,w,h) => {
                Desk.Text(g,"坚果云同步",16,10,200,28,15,Desk.Ink,true);
                Desk.Text(g,target ?? "尚未指定同步目录",16,42,409,35,13,target==null ? Desk.Muted : Desk.Ink);
                Desk.Text(g,"仅复制单独添加的音频、工作台新导入的音乐和配套歌词。整目录扫描不触发复制。",16,125,516,31,12,Desk.Muted);
            });
            string extras = "FFmpeg  " + (File.Exists(AudioImport.Local("ffmpeg.exe")) ? "已安装" : "未安装") +
                "    ·    yt-dlp  " + (File.Exists(AudioImport.Local("yt-dlp.exe")) ? "已安装" : "未安装");
            Ui.Paint(d, (g,w,h) => Desk.Text(g, "应用专用工具    "+extras, 21, 478, 338, 35, 12, Desk.Muted));
            var apply = MainButton("保存设置", () => {
                if (auto.Checked && !Directory.Exists(target)) { MessageBox.Show(d,"请选择可用的同步目录。"); return; }
                var updated = roots.Items.Cast<string>().ToList();
                var fresh = updated.Except(library.Roots, StringComparer.OrdinalIgnoreCase).ToArray();
                library.Roots = updated;
                library.SyncFolder = target;
                library.AutoCopy = auto.Checked;
                Save(); d.Close();
                if (fresh.Length!=0) Scan(fresh,false);
                else info.Text = target==null ? "已保存曲库设置" : (library.AutoCopy ? "自动同步 · " : "手动同步 · ") + target;
            });
            Confirm(d,apply);
            ListStyle(roots,29,(g,w,h,i,selected)=>Desk.Text(g,roots.Items[i].ToString(),9,0,w-18,h,12,selected ? Rose : Desk.Ink));
            return d;
        }
    }
}
