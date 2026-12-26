using System;
using System.Drawing;
using System.Drawing.Drawing2D;

internal static class ToolPanel
{
    const string Name = "SwiftTune";
    static readonly Color Tint = Color.FromArgb(unchecked((int)0xff000000) | 0xFF788B);

    // Keep the notification-area symbol distinct at 16 px. The panel and
    // application icon use the full colour version of the same symbol.
    internal static Icon MakeIcon()
    {
        return StatusIcon.Create((g,n) => {
            g.ScaleTransform(n/24f, n/24f);
            g.TranslateTransform(-3,-3);
            DrawMark(g,StatusIcon.Foreground,2.4f);
        });
    }
    static void DrawIcon(Graphics g,int x,int y,int size)
    {
        var before = g.Save();
        g.TranslateTransform(x,y);
        g.ScaleTransform(size/30f,size/30f);
        using (var shape = TrayPanel.Round(.5f,.5f,29,29,7.7f))
        using (var fill = new LinearGradientBrush(new PointF(10,-1),new PointF(20,31),Tint,
            Color.FromArgb(unchecked((int)0xff000000) | 0xE62757)))
        using (var pen = new Pen(Color.FromArgb(78,Color.White),.8f))
        {
            g.FillPath(fill,shape);
            g.DrawPath(pen,shape);
        }
        DrawMark(g,Color.White,1.85f);
        g.Restore(before);
    }
    static void DrawMark(Graphics g,Color ink,float weight)
    {
        using (var p = new Pen(ink,weight) { StartCap=LineCap.Round, EndCap=LineCap.Round, LineJoin=LineJoin.Round })
        using (var fill = new SolidBrush(ink))
        {
            g.FillEllipse(fill, 6.3f, 19.3f, 6.4f, 5);
            g.FillEllipse(fill, 16.5f, 17.1f, 6.4f, 5);
            Stroke(g, p, 11.8f, 21.3f, 11.8f, 8.8f, 22, 6.6f, 22, 19.2f);
            g.DrawLine(p, 11.8f, 9.7f, 22, 7.5f);
            g.DrawLine(p, 11.8f, 10.7f, 22, 8.5f);
        }
    }
    static void Stroke(Graphics g, Pen p, params float[] xy)
    {
        PointF[] points = new PointF[xy.Length / 2];
        for (int i = 0; i < points.Length; i++) points[i] = new PointF(xy[2*i], xy[2*i + 1]);
        g.DrawLines(p, points);
    }

    internal static int Header(TrayPanel p,string badge,Color? color=null)
    {
        int margin = 16;
        DrawIcon(p.G,margin,13,30);
        p.Text(Name,55,11,136,33,16,TrayPanel.Ink,true);
        if (!String.IsNullOrEmpty(badge))
        {
            var c = color ?? TrayPanel.Accent;
            int width = Math.Min(p.Width-184,Math.Max(54,18+badge.Length*12));
            int x = p.Width-margin-width;
            p.Box(x,16,width,24,12,Color.FromArgb(30,c));
            p.Text(badge,x+5,16,width-10,24,12,c,true,1);
        }
        p.Rule(margin,55,p.Width-margin*2);
        return 64;
    }
    internal static void Footer(TrayPanel p,int y,string openText="打开主窗口",Action open=null)
    {
        if (p.Preview) { p.Finish(y+12); return; }
        p.Rule(16,y+5,p.Width-32);
        y += 14;
        int right = p.Width-79;
        bool hot = p.Hit(openText,12,y,right-17,34,open ?? ToolBridge.Show);
        if (hot) p.Box(12,y,right-17,34,8,TrayPanel.Hover);
        p.Symbol("\uE8A7",16,y+3,28,TrayPanel.Accent);
        p.Text(openText,50,y,right-65,34,13,TrayPanel.Ink);
        if (p.Hit("退出 "+Name,right,y,66,34,ToolBridge.Quit)) p.Box(right,y,66,34,8,TrayPanel.Hover);
        p.Symbol("\uE7E8",right+1,y+3,28,TrayPanel.Muted);
        p.Text("退出",right+31,y,32,34,12,TrayPanel.Muted);
        p.Finish(y+46);
    }
    internal static void Toggle(TrayPanel p,string label,int y,bool on,Action change)
    {
        if (p.Hit(label,12,y,p.Width-24,36,change,false)) p.Box(12,y,p.Width-24,36,9,TrayPanel.Surface);
        p.Text(label,18,y,p.Width-84,36,13,TrayPanel.Ink);
        int x = p.Width-51;
        p.Box(x,y+9,33,18,9,on ? Color.FromArgb(44,139,244) : Color.FromArgb(83,85,94));
        p.Box(x+(on ? 17 : 2),y+11,14,14,7,Color.White);
    }
    internal static void Meter(TrayPanel p,int x,int y,int width,double fraction,Color color)
    {
        p.Box(x,y,width,6,3,TrayPanel.Line);
        if (fraction > 0) p.Box(x,y,Math.Max(2,(int)Math.Round(width*Math.Min(fraction,1))),6,3,color);
    }
}
