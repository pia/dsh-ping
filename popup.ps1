<#
  dsh-ping popup host — one native WPF process that owns every toast window.
  Node writes one JSON line per notification to stdin; this process stacks the
  windows at the bottom-right of the primary screen, reflows them with a short
  slide animation when one closes, plays the ding-dong chime, and exits once
  stdin has ended and the last window is closed.

    stdin line: {"title":"..."}
    env: DSH_PING_CHIME       path to the chime WAV
         DSH_PING_SOUND       "0" mutes the chime
#>
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

Add-Type -ReferencedAssemblies 'System.dll', 'System.Core.dll' @"
using System;
using System.Collections.Concurrent;
using System.IO;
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
"@

$script:soundEnabled = $env:DSH_PING_SOUND -ne '0'
$script:chimePath = $env:DSH_PING_CHIME

$script:area = [System.Windows.SystemParameters]::WorkArea
$script:width = 404
$script:height = 170
$script:step = 158          # vertical distance between stacked windows
$script:left = $script:area.Right - $script:width - 2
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
                 Text="本轮对话已完成，点击「关闭」收起提醒"/>
      <Button Grid.Row="2" x:Name="CloseButton" HorizontalAlignment="Right" Width="76" Height="30"
              Content="关闭" Cursor="Hand" Focusable="False" FontFamily="Microsoft YaHei UI, Segoe UI"
              FontSize="13" Foreground="#FFFFFFFF">
        <Button.Template>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" CornerRadius="8" Background="#FF2F6FE0">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#FF3F7FEF"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#FF2559B8"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Button.Template>
      </Button>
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
    for ($i = 0; $i -lt $script:windows.Count; $i++) {
        $w = $script:windows[$i]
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

$script:ShowToast = {
    param([string]$Title)
    if ([string]::IsNullOrWhiteSpace($Title)) { $Title = '对话已完成' }

    $doc = New-Object System.Xml.XmlDocument
    $doc.LoadXml($script:xaml)
    $reader = New-Object System.Xml.XmlNodeReader $doc
    $w = [System.Windows.Markup.XamlReader]::Load($reader)

    $w.Title = $Title
    $w.FindName('TitleText').Text = $Title
    $w.Tag = @{ AllowClose = $false }
    $w.Left = $script:left
    $w.Top = [double](& $script:TopFor 0)
    $w.Opacity = 0
    $w.Add_Closing($script:OnClosing)
    $w.Add_Closed($script:OnClosed)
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
    $line = $null
    while ([DshPingPipe]::TryNext([ref]$line)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $title = ''
        try { $title = [string]($line | ConvertFrom-Json).title } catch { $title = '' }
        & $script:ShowToast $title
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
$script:timer = New-Object System.Windows.Threading.DispatcherTimer
$script:timer.Interval = [TimeSpan]::FromMilliseconds(60)
$script:timer.Add_Tick($script:OnTick)
$script:timer.Start()
$script:app.Run() | Out-Null
exit 0
