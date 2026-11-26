# The small "Open in which Claude?" window that router.ps1 shows when several Claudes are open.
# Dot-source after Common.ps1.

# Claude windows to offer: your main Claude plus every extra account. Without -All, only open ones.
function Get-CAChoices($Config, [switch]$All) {
    $mainName = if ($Config -and $Config.main.name) { $Config.main.name } else { 'Claude' }
    # Accents go into the window's markup, so only well-formed colours are used.
    $safe = { param($c, $fallback) if ("$c" -match '^#[0-9A-Fa-f]{6}\z') { "$c" } else { $fallback } }
    $list = @([pscustomobject]@{ key = 'main'; name = $mainName; accent = (& $safe $Config.main.accent '#DB704C'); image = (Resolve-CAPath $Config.main.image) })
    foreach ($a in @($Config.accounts)) {
        if ($a) { $list += [pscustomobject]@{ key = $a.id; name = $a.name; accent = (& $safe $a.accent '#8F8F8F'); image = (Resolve-CAPath $a.image); account = $a } }
    }
    if ($All) { return $list }
    $procs = Get-CAClaudeProcesses
    @($list | Where-Object {
        $c = $_
        if ($c.key -eq 'main') { [bool]($procs | Where-Object { -not (Get-CADataDirArg $_.CommandLine) }) }
        else { [bool]($procs | Where-Object { Test-CASamePath (Get-CADataDirArg $_.CommandLine) $c.account.dataDir }) }
    })
}

# Shows the window and returns the chosen key ('main' or an account ID), or $null if cancelled.
# $LinkText is shown under the title; pass a shortened link, never one with its query string.
# -RenderTo draws the window to a PNG instead of showing it (tools\preview-chooser.ps1 uses it).
function Show-CAChooser($Choices, [string]$LinkText, [ValidateSet('auto', 'light', 'dark')][string]$Theme = 'auto', [string]$RenderTo) {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
    $light = if ($Theme -eq 'auto') {
        (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction SilentlyContinue).AppsUseLightTheme -eq 1
    } else { $Theme -eq 'light' }
    # Warm neutrals that sit next to Claude's own UI; each account keeps its icon colour as accent.
    $c = if ($light) {
        @{ BG = '#FAF9F5'; CARD = '#F1EFE8'; HOVER = '#E9E6DD'; PRESS = '#E0DCD1'; LINE = '#DEDAD0'; TEXT = '#1F1E1D'; MUTED = '#6F6C64' }
    } else {
        @{ BG = '#262624'; CARD = '#2F2F2C'; HOVER = '#383835'; PRESS = '#2A2A28'; LINE = '#3E3D3A'; TEXT = '#F3F1EA'; MUTED = '#A29F96' }
    }
    $perRow = [Math]::Min($Choices.Count, 3)
    $c.ROWWIDTH = [string](192 * $perRow + 10 * ($perRow - 1))

    $buttons = for ($i = 0; $i -lt $Choices.Count; $i++) {
        $margin = if ($i % $perRow -eq 0) { '0,0,0,10' } else { '10,0,0,10' }
        $key = if ($i -lt 9) { [string]($i + 1) } else { '' }
        @"
        <Button x:Name="Pick$i" Style="{StaticResource Account}" Tag="$($Choices[$i].accent)" Width="192" Margin="$margin">
          <DockPanel>
            <Image x:Name="Img$i" Width="32" Height="32" DockPanel.Dock="Left" RenderOptions.BitmapScalingMode="HighQuality"/>
            <Border Style="{StaticResource Key}" DockPanel.Dock="Right" Visibility="$(if ($key) { 'Visible' } else { 'Collapsed' })">
              <TextBlock Text="$key" FontSize="11" Foreground="@@MUTED@@"/>
            </Border>
            <TextBlock x:Name="Name$i" Margin="11,0,8,0" FontSize="13.5" FontWeight="SemiBold" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
          </DockPanel>
        </Button>
"@
    }

    $xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Open Claude link" WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ResizeMode="NoResize" SizeToContent="WidthAndHeight" Topmost="True" ShowInTaskbar="False"
        WindowStartupLocation="CenterScreen" UseLayoutRounding="True" SnapsToDevicePixels="True"
        FontFamily="Segoe UI Variable Text, Segoe UI">
  <Window.Resources>
    <Style x:Key="Account" TargetType="Button">
      <Setter Property="Background" Value="@@CARD@@"/>
      <Setter Property="BorderBrush" Value="@@LINE@@"/>
      <Setter Property="Foreground" Value="@@TEXT@@"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="1" CornerRadius="8" Padding="12,11,10,11">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="@@HOVER@@"/>
                <Setter TargetName="Bd" Property="BorderBrush" Value="{Binding Tag, RelativeSource={RelativeSource TemplatedParent}}"/>
              </Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True">
                <Setter TargetName="Bd" Property="BorderBrush" Value="{Binding Tag, RelativeSource={RelativeSource TemplatedParent}}"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="@@PRESS@@"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Key" TargetType="Border">
      <Setter Property="BorderBrush" Value="@@LINE@@"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="4"/>
      <Setter Property="Padding" Value="6,0,6,1"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
    </Style>
    <Style x:Key="Close" TargetType="Button">
      <Setter Property="Foreground" Value="@@MUTED@@"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="Transparent" CornerRadius="6" Width="28" Height="28">
              <TextBlock Text="&#xE711;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="10"
                         Foreground="{TemplateBinding Foreground}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="@@HOVER@@"/>
                <Setter Property="Foreground" Value="@@TEXT@@"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Border x:Name="Root" Margin="20" Background="@@BG@@" BorderBrush="@@LINE@@" BorderThickness="1" CornerRadius="10">
    <Border.Effect>
      <DropShadowEffect BlurRadius="30" ShadowDepth="8" Direction="270" Opacity="0.4" Color="Black"/>
    </Border.Effect>
    <StackPanel Margin="20,14,14,10">
      <Grid>
        <TextBlock Text="Open in which Claude?" FontSize="15" FontWeight="SemiBold" Foreground="@@TEXT@@" VerticalAlignment="Center"/>
        <Button x:Name="CloseBtn" Style="{StaticResource Close}" HorizontalAlignment="Right" ToolTip="Cancel (Esc)"/>
      </Grid>
      <TextBlock x:Name="LinkText" Margin="0,0,6,16" FontFamily="Cascadia Mono, Consolas" FontSize="11.5"
                 Foreground="@@MUTED@@" TextTrimming="CharacterEllipsis" MaxWidth="@@ROWWIDTH@@" HorizontalAlignment="Left"/>
      <WrapPanel Width="@@ROWWIDTH@@" Margin="0,0,6,0">
@@BUTTONS@@
      </WrapPanel>
    </StackPanel>
  </Border>
</Window>
'@
    $xaml = $xaml.Replace('@@BUTTONS@@', ($buttons -join "`n"))
    foreach ($k in $c.Keys) { $xaml = $xaml.Replace("@@$k@@", $c[$k]) }

    $w = [Windows.Markup.XamlReader]::Parse($xaml)
    function New-Bitmap([string]$Path) {
        $bi = New-Object Windows.Media.Imaging.BitmapImage
        $bi.BeginInit(); $bi.UriSource = New-Object Uri($Path); $bi.CacheOption = 'OnLoad'; $bi.EndInit(); $bi
    }
    $script:CAChoice = $null
    # Names and the link are set as plain text, never as markup.
    for ($i = 0; $i -lt $Choices.Count; $i++) {
        $ch = $Choices[$i]
        if ($ch.image -and (Test-Path -LiteralPath $ch.image)) { $w.FindName("Img$i").Source = New-Bitmap $ch.image }
        $w.FindName("Name$i").Text = $ch.name
        $w.FindName("Pick$i").Add_Click({ param($s, $e) $script:CAChoice = $Choices[[int]($s.Name -replace '^Pick', '')].key; $w.Close() })
    }
    $w.FindName('LinkText').Text = $LinkText
    $w.FindName('CloseBtn').Add_Click({ $w.Close() })
    $w.Add_KeyDown({
        param($s, $e)
        if ($e.Key -eq 'Escape') { $w.Close(); return }
        $n = -1
        if ("$($e.Key)" -match '^(D|NumPad)([1-9])$') { $n = [int]$Matches[2] - 1 }
        if ($n -ge 0 -and $n -lt $Choices.Count) { $script:CAChoice = $Choices[$n].key; $w.Close() }
    })
    $w.FindName('Root').Add_MouseLeftButtonDown({ param($s, $e) if ($e.OriginalSource -isnot [Windows.Controls.Button]) { try { $w.DragMove() } catch {} } })
    $w.Add_ContentRendered({ $w.Activate() | Out-Null })

    if ($RenderTo) {
        $root = $w.Content; $w.Content = $null
        $root.Measure((New-Object Windows.Size([double]::PositiveInfinity, [double]::PositiveInfinity)))
        $root.Arrange((New-Object Windows.Rect($root.DesiredSize))); $root.UpdateLayout()
        $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap([int]($root.DesiredSize.Width * 2), [int]($root.DesiredSize.Height * 2), 192, 192, [Windows.Media.PixelFormats]::Pbgra32)
        $bmp.Render($root)
        $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
        $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
        $fs = [IO.File]::Create($RenderTo)
        try { $enc.Save($fs) } finally { $fs.Close() }
        return $null
    }
    [void]$w.ShowDialog()
    $script:CAChoice
}
