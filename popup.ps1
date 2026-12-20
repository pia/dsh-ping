<#
  dsh-ping popup host — one native WPF process that owns every toast window.

  Node writes one JSON line per notification to stdin:
      {"title":"...","id":"<session id>"}
  This process stacks the windows at the bottom-right of the primary screen,
  reflows them with a short slide animation when one closes, plays the soft
  chime, and exits once stdin has ended and the last window is closed.

  When the user clicks 查看 on a toast, the host writes one JSON line to stdout:
      {"action":"open","sessionId":"<session id>"}
  and then closes that toast (the same closing path as 关闭, so the windows
  above it slide down). 查看 opens the conversation and dismisses its toast in
  one click; 关闭 dismisses without opening anything.

    env: DSH_PING_CHIME       path to the chime WAV
         DSH_PING_SOUND       "0" mutes the chime
#>
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

Add-Type -ReferencedAssemblies 'System.dll', 'System.Core.dll' @"
using System;
using System.Collections.Concurrent;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public static class DshPingPipe {
    public static readonly ConcurrentQueue<string> Lines = new ConcurrentQueue<string>();
    public static volatile bool Closed = false;

    public static void Start() {
        Thread thread = new Thread(delegate () {
            try {
                StreamReader reader = new StreamReader(Console.OpenStandardInput(), new UTF8Encoding(false));
                string line;
                while ((line = reader.ReadLine()) != null) Lines.Enqueue(line);
            } catch (Exception) { }
            Closed = true;
        });
        thread.IsBackground = true;
        thread.Start();
    }

    public static bool TryNext(out string line) {
        return Lines.TryDequeue(out line);
    }
}

public static class DshPingScreen {
    [StructLayout(LayoutKind.Sequential)]
    private struct RECT { public int Left, Top, Right, Bottom; }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool SystemParametersInfo(uint action, uint param, out RECT rect, uint winIni);

    [DllImport("user32.dll")]
    private static extern uint GetDpiForSystem();

    // Work area of the primary display in WPF device-independent units,
    // read fresh on every call. Neither WPF's SystemParameters.WorkArea nor
    // the old script-level copy can be cached here: this host is long-lived,
    // and a remote session (virtual display) can change the resolution while
    // the process keeps running. SystemParametersInfo returns physical pixels
    // once WPF has made the process DPI-aware, so divide by the DPI scale.
    public static double[] GetWorkArea() {
        RECT rect;
        if (!SystemParametersInfo(0x0030, 0, out rect, 0)) return null;
        uint dpi = GetDpiForSystem();
        double scale = dpi > 0 ? dpi / 96.0 : 1.0;
        return new double[] { rect.Left / scale, rect.Top / scale, rect.Right / scale, rect.Bottom / scale };
    }
}
"@

$script:soundEnabled = $env:DSH_PING_SOUND -ne '0'
$script:chimePath = $env:DSH_PING_CHIME

$script:width = 404
$script:height = 170
$script:step = 158          # vertical distance between stacked windows
$script:area = $null
$script:left = 0
$script:windows = New-Object System.Collections.ArrayList   # index 0 = bottom-most (newest)
$script:pipeClosed = $false
$script:timer = $null
$script:app = $null

$script:xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="dsh-ping" WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ResizeMode="NoResize" ShowInTaskbar="False" Topmost="True" ShowActivated="False"
        Width="404" Height="170" WindowStartupLocation="Manual">
  <Window.Resources>
    <Style x:Key="PingButton" TargetType="Button">
      <Setter Property="Width" Value="76"/>
      <Setter Property="Height" Value="30"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="FontFamily" Value="Microsoft YaHei UI, Segoe UI"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Foreground" Value="#FFFFFFFF"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" CornerRadius="8" Background="{TemplateBinding Background}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Opacity" Value="0.88"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="Bd" Property="Opacity" Value="0.72"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="Bd" Property="Opacity" Value="0.35"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>
  <Border Margin="12" CornerRadius="12" Background="#FF1D2026" BorderBrush="#FF333945" BorderThickness="1">
    <Border.Effect>
      <DropShadowEffect BlurRadius="18" ShadowDepth="4" Opacity="0.45" Direction="270" Color="#FF000000"/>
    </Border.Effect>
    <Grid Margin="18,14,16,14">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>
      <StackPanel Grid.Row="0" Orientation="Horizontal">
        <Border Width="34" Height="34" CornerRadius="17" Background="#FF20364F" Margin="0,0,10,0" VerticalAlignment="Center">
          <Path Width="18" Height="18" Stretch="Uniform" Fill="#FF8CC8FF"
                Data="M12,2 C8.69,2 6,4.69 6,8 L6,13 L4,15 L4,16.5 L20,16.5 L20,15 L18,13 L18,8 C18,4.69 15.31,2 12,2 Z M10,18 C10,19.1 10.9,20 12,20 C13.1,20 14,19.1 14,18 Z"
                HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <TextBlock x:Name="TitleText" VerticalAlignment="Center" Width="310" Foreground="#FFF2F4F8"
                   FontFamily="Microsoft YaHei UI, Segoe UI" FontSize="17" FontWeight="SemiBold"
                   TextTrimming="CharacterEllipsis" TextWrapping="NoWrap" Text="对话已完成"/>
      </StackPanel>
      <TextBlock Grid.Row="1" x:Name="BodyText" Margin="0,8,0,0" VerticalAlignment="Top"
                 Foreground="#FFA8B0BC" FontFamily="Microsoft YaHei UI, Segoe UI" FontSize="13"
                 TextWrapping="Wrap" Text="本轮对话已完成，点击「查看」打开对话，或点「关闭」收起提醒"/>
      <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right">
        <Button x:Name="ViewButton" Content="查看" Style="{StaticResource PingButton}" Background="#FF2F6FE0" Margin="0,0,8,0"/>
        <Button x:Name="CloseButton" Content="关闭" Style="{StaticResource PingButton}" Background="#FF3B4150" Margin="0"/>
      </StackPanel>
    </Grid>
  </Border>
</Window>
'@

# Sound player is created once; Play() is asynchronous.
$script:player = $null
if ($script:soundEnabled) {
    if ($script:chimePath -and (Test-Path -LiteralPath $script:chimePath)) {
        try { $script:player = New-Object System.Media.SoundPlayer $script:chimePath } catch { $script:player = $null }
    }
    if ($null -eq $script:player) {
        try { $script:player = [System.Media.SystemSounds]::Asterisk } catch { $script:player = $null }
    }
}

# Re-read the current primary work area; returns $true when it changed.
$script:UpdateArea = {
    $bounds = [DshPingScreen]::GetWorkArea()
    if ($null -eq $bounds) { return $false }
    $newArea = [System.Windows.Rect]::new($bounds[0], $bounds[1], $bounds[2] - $bounds[0], $bounds[3] - $bounds[1])
    if ($null -ne $script:area -and
        $newArea.Left -eq $script:area.Left -and $newArea.Top -eq $script:area.Top -and
        $newArea.Width -eq $script:area.Width -and $newArea.Height -eq $script:area.Height) {
        return $false
    }
    $script:area = $newArea
    $script:left = $script:area.Right - $script:width - 2
    return $true
}

# Top position of a window at stack index N (0 = bottom-most).
$script:TopFor = {
    param([int]$Index)
    $raw = $script:area.Bottom - $script:height - 2 - $Index * $script:step
    $floor = $script:area.Top + 4
    if ($raw -lt $floor) { return [double]$floor }
    return [double]$raw
}

# Move every window to its slot; windows that changed slot glide there.
$script:Relayout = {
    $left = [double]$script:left
    for ($i = 0; $i -lt $script:windows.Count; $i++) {
        $w = $script:windows[$i]
        if ([Math]::Abs([double]$w.Left - $left) -ge 0.5) { $w.Left = $left }
        $target = [double](& $script:TopFor $i)
        $from = [double]$w.Top
        if ([Math]::Abs($from - $target) -lt 0.5) { continue }
        $anim = New-Object System.Windows.Media.Animation.DoubleAnimation
        $anim.From = $from
        $anim.To = $target
        $anim.Duration = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(240))
        $ease = New-Object System.Windows.Media.Animation.CubicEase
        $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
        $anim.EasingFunction = $ease
        $w.BeginAnimation([System.Windows.Window]::TopProperty, $anim)
    }
}

# Only the 关闭 button may close a window; Alt+F4 and WM_CLOSE are cancelled.
$script:OnClosing = {
    param($sender, $eventArgs)
    if (-not $sender.Tag.AllowClose) { $eventArgs.Cancel = $true }
}

$script:OnClosed = {
    param($sender, $eventArgs)
    $index = $script:windows.IndexOf($sender)
    if ($index -ge 0) { [void]$script:windows.RemoveAt($index) }
    & $script:Relayout
    if ($script:pipeClosed -and $script:windows.Count -eq 0) {
        $script:timer.Stop()
        $script:app.Shutdown()
    }
}

$script:OnCloseClick = {
    param($sender, $eventArgs)
    $w = [System.Windows.Window]::GetWindow($sender)
    if ($null -ne $w) {
        $w.Tag.AllowClose = $true
        $w.Close()
    }
}

# 查看: tell Node which conversation to open, then close this toast.
$script:OnViewClick = {
    param($sender, $eventArgs)
    $w = [System.Windows.Window]::GetWindow($sender)
    if ($null -eq $w) { return }
    $id = [string]$w.Tag.SessionId
    if ([string]::IsNullOrWhiteSpace($id)) { return }
    try {
        $payload = @{ action = 'open'; sessionId = $id } | ConvertTo-Json -Compress
        [Console]::Out.Write($payload + "`n")
        [Console]::Out.Flush()
    } catch { }
    $w.Tag.AllowClose = $true
    $w.Close()
}

$script:ShowToast = {
    param([string]$Title, [string]$SessionId)
    if ([string]::IsNullOrWhiteSpace($Title)) { $Title = '对话已完成' }

    $doc = New-Object System.Xml.XmlDocument
    $doc.LoadXml($script:xaml)
    $reader = New-Object System.Xml.XmlNodeReader $doc
    $w = [System.Windows.Markup.XamlReader]::Load($reader)

    $w.Title = $Title
    $w.FindName('TitleText').Text = $Title
    $w.Tag = @{ AllowClose = $false; SessionId = $SessionId }
    [void](& $script:UpdateArea)
    $w.Left = $script:left
    $w.Top = [double](& $script:TopFor 0)
    $w.Opacity = 0
    $w.Add_Closing($script:OnClosing)
    $w.Add_Closed($script:OnClosed)
    $viewButton = $w.FindName('ViewButton')
    if ([string]::IsNullOrWhiteSpace($SessionId)) { $viewButton.IsEnabled = $false }
    $viewButton.Add_Click($script:OnViewClick)
    $w.FindName('CloseButton').Add_Click($script:OnCloseClick)

    # Newest toast takes the bottom slot; older ones glide up to make room.
    [void]$script:windows.Insert(0, $w)
    $w.Show()
    & $script:Relayout

    $fade = New-Object System.Windows.Media.Animation.DoubleAnimation
    $fade.From = 0.0
    $fade.To = 1.0
    $fade.Duration = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(180))
    $w.BeginAnimation([System.Windows.Window]::OpacityProperty, $fade)

    if ($script:soundEnabled -and $null -ne $script:player) {
        try { $script:player.Play() } catch { }
    }
}

$script:OnTick = {
    if ($script:windows.Count -gt 0 -and (& $script:UpdateArea)) { & $script:Relayout }
    $line = $null
    while ([DshPingPipe]::TryNext([ref]$line)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $title = ''
        $sid = ''
        try {
            $payload = $line | ConvertFrom-Json
            $title = [string]$payload.title
            if ($null -ne $payload.id) { $sid = [string]$payload.id }
        } catch { }
        & $script:ShowToast $title $sid
    }
    if ([DshPingPipe]::Closed) {
        $script:pipeClosed = $true
        if ($script:windows.Count -eq 0) {
            $script:timer.Stop()
            $script:app.Shutdown()
        }
    }
}

[DshPingPipe]::Start()

$script:app = New-Object System.Windows.Application
$script:app.ShutdownMode = [System.Windows.ShutdownMode]::OnExplicitShutdown
# After the Application exists WPF has made the process DPI-aware, so the
# work-area read below uses the same unit space as Window.Left / Window.Top.
[void](& $script:UpdateArea)
$script:timer = New-Object System.Windows.Threading.DispatcherTimer
$script:timer.Interval = [TimeSpan]::FromMilliseconds(60)
$script:timer.Add_Tick($script:OnTick)
$script:timer.Start()
$script:app.Run() | Out-Null
exit 0
