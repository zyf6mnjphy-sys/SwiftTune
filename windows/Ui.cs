using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

// Layout is expressed in 96-dpi units, including custom painted content.
internal static class Ui
{
    internal static readonly float Scale;
    static Ui()
    {
        var area = Screen.PrimaryScreen.WorkingArea;
        using (var g = Graphics.FromHwnd(IntPtr.Zero))
            Scale = Math.Min(g.DpiX/96f, Math.Min((area.Width-24)/903f, (area.Height-56)/532f));
    }
    internal static int Px(int units) { return (int)Math.Round(units * Scale); }
    internal static int W(Control c) { return (int)Math.Round(c.ClientSize.Width / Scale); }
    internal static int H(Control c) { return (int)Math.Round(c.ClientSize.Height / Scale); }
    internal static void At(Control c, int x, int y, int w, int h)
    {
        c.SetBounds(Px(x), Px(y), Math.Max(1, Px(x+w)-Px(x)), Math.Max(1, Px(y+h)-Px(y)));
    }
    internal static void Setup(Form form, string name, int width, int height, int minWidth, int minHeight)
    {
        form.AutoScaleMode = AutoScaleMode.None;
        form.Text = name;
        form.BackColor = Desk.Bg;
        form.ForeColor = Desk.Ink;
        form.Font = Desk.Font(Px(13));
        form.StartPosition = FormStartPosition.CenterScreen;
        Size area = Screen.PrimaryScreen.WorkingArea.Size;
        form.MinimumSize = new Size(Math.Min(area.Width, Px(minWidth)+16), Math.Min(area.Height, Px(minHeight)+40));
        form.ClientSize = new Size(Math.Min(Px(width), area.Width-24), Math.Min(Px(height), area.Height-56));
    }
    internal static void Arrange(Control parent, Action run)
    {
        parent.ClientSizeChanged += (s,e) => run();
        run();
    }
    internal static void Paint(Control c, Action<Graphics,int,int> draw)
    {
        c.Resize += (s,e) => c.Invalidate();
        c.Paint += (s,e) => {
            var g = e.Graphics;
            var state = g.Save();
            try
            {
                g.ScaleTransform(Scale, Scale);
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
                draw(g, W(c), H(c));
            }
            finally { g.Restore(state); }
        };
    }
    internal static DeskButton Button(string text, Action run, bool main = false)
    {
        var b = new DeskButton { Text = text, Primary = main, Font = Desk.Font(Px(13), main), Cursor = Cursors.Hand };
        b.Click += (s,e) => run();
        return b;
    }
    internal static DeskCard Input(TextBox box, string label)
    {
        var frame = new DeskCard { BackColor = Desk.Field, Radius = 9 };
        box.Dock = DockStyle.None;
        box.BorderStyle = BorderStyle.None;
        box.BackColor = Desk.Field;
        box.ForeColor = Desk.Ink;
        box.AccessibleName = label;
        frame.Controls.Add(box);
        Arrange(frame, () => {
            int height = box.Multiline ? H(frame)-20 : Math.Max(14, (int)Math.Ceiling(box.PreferredHeight/Scale));
            At(box, 12, Math.Max(2, (H(frame)-height)/2), W(frame)-24, height);
        });
        frame.Click += (s,e) => box.Focus();
        return frame;
    }
}
