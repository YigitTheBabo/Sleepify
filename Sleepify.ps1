#requires -Version 5.1
<#
    Sleepify - Sleep Mode 3.0 için arayüz (WPF)
    Bu dosya yalnızca arayüzdür; asıl işi Engine\Sleep_Mode_3_0.ps1 yapar.
    Başlatmak için Sleepify.cmd dosyasına çift tıkla.
#>
$ErrorActionPreference = 'Stop'
if ($SleepifyDir) { $Script:AppDir = $SleepifyDir; $Script:SelfPath = Join-Path $SleepifyDir 'Sleepify.ps1'; $Script:InExe = $true }
else { $Script:AppDir = Split-Path -Parent $MyInvocation.MyCommand.Path; $Script:SelfPath = $MyInvocation.MyCommand.Path; $Script:InExe = $false }
$Script:Engine = Join-Path $Script:AppDir 'Engine\Sleep_Mode_3_0.ps1'
$Script:IconFile = Join-Path $Script:AppDir 'assets\sleepify.ico'
$Script:DataDir = Join-Path $env:ProgramData 'Sleepify'
$Script:SettingsFile = Join-Path $Script:DataDir 'settings.json'
$Script:EngineDir = Join-Path $env:ProgramData 'SleepMode3'
$Script:StateFile = Join-Path $Script:EngineDir 'state.json'
$Script:LogFile = Join-Path $Script:EngineDir 'sleepmode3.log'

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms
$Script:SharedFile = Join-Path $Script:AppDir 'SleepifyShared.ps1'
if (-not (Test-Path -LiteralPath $Script:SharedFile)) { [void][System.Windows.MessageBox]::Show("SleepifyShared.ps1 bulunamadı. Klasörü bozmadan kullan.", 'Sleepify', 'OK', 'Error'); exit 1 }
. ([scriptblock]::Create([IO.File]::ReadAllText($Script:SharedFile, [Text.Encoding]::UTF8)))
$Script:ServerPath = Join-Path $Script:AppDir 'Sleepify_Server.ps1'
. ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $Script:AppDir 'SleepifyOcr.ps1'), [Text.Encoding]::UTF8)))
try {
    Add-Type -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);' -Name Shell -Namespace Sleepify -ErrorAction Stop
    [void][Sleepify.Shell]::SetCurrentProcessExplicitAppUserModelID('Sleepify.App.1')
}
catch { }

function Show-Error([string]$msg) {
    [void][System.Windows.MessageBox]::Show($msg, 'Sleepify', 'OK', 'Error')
}
$Script:ErrLog = Join-Path $env:TEMP 'Sleepify_hata.log'
function Write-Err([string]$m) {
    try { Add-Content -LiteralPath $Script:ErrLog -Value ('{0} {1}' -f (Get-Date -Format s), $m) -Encoding UTF8 } catch { }
}
trap {
    Write-Err ($_ | Out-String)
    Show-Error ("Sleepify açılamadı:`n`n" + $_.Exception.Message + "`n`nSatır: " + $_.InvocationInfo.ScriptLineNumber + "`nKayıt: " + $Script:ErrLog)
    exit 1
}

# ---- Yönetici izni (vbs zaten ister; doğrudan çalıştırılırsa burada da istenir) ----
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$isAdmin = (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    try {
        Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-STA', '-File', ('"{0}"' -f $Script:SelfPath))
    }
    catch { Show-Error 'Sleepify güç ayarlarını değiştirdiği için yönetici izni gerekiyor.' }
    exit
}
if (-not (Test-Path -LiteralPath $Script:Engine)) { Show-Error "Motor dosyası bulunamadı:`n$Script:Engine`n`nSleepify klasörünü bozmadan kullan."; exit 1 }

# Tek pencere
$createdNew = $false
$Script:Mutex = New-Object System.Threading.Mutex($true, 'Global\Sleepify_UI', [ref]$createdNew)
if (-not $createdNew) { Show-Error 'Sleepify zaten açık.'; exit 0 }

# ------------------------------------------------------------------------------
#  AYARLAR
# ------------------------------------------------------------------------------
$Script:Defaults = [ordered]@{
    Theme = 'Dark'; FinishAction = 'None'; DisplayOff = 1; CpuMax = 70; Epp = 75
    IdleMinutes = 15; IdleKBps = 50; LimitOthers = $true; DisableBoost = $true; LidNothing = $true
    Unprotected = @(); ExtraProtect = ''; DarkScreen = $true; TrackMethod = 'Classic'; DarkBeforeOcr = $true
}
$Script:Cfg = [ordered]@{}
foreach ($k in $Script:Defaults.Keys) { $Script:Cfg[$k] = $Script:Defaults[$k] }
try {
    if (Test-Path -LiteralPath $Script:SettingsFile) {
        $j = Get-Content -Raw -LiteralPath $Script:SettingsFile -Encoding UTF8 | ConvertFrom-Json
        foreach ($k in @($Script:Defaults.Keys)) {
            if ($null -ne $j.$k) { $Script:Cfg[$k] = $j.$k }
        }
    }
}
catch { }

function Save-Settings {
    try {
        if (-not (Test-Path -LiteralPath $Script:DataDir)) { New-Item -ItemType Directory -Path $Script:DataDir -Force | Out-Null }
        ($Script:Cfg | ConvertTo-Json -Depth 4) | Set-Content -LiteralPath $Script:SettingsFile -Encoding UTF8
        $Script:SettingsStamp = (Get-Item -LiteralPath $Script:SettingsFile).LastWriteTimeUtc
    }
    catch { }
}


# ------------------------------------------------------------------------------
#  XAML
# ------------------------------------------------------------------------------
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Sleepify" Width="960" Height="700" MinWidth="860" MinHeight="620"
        WindowStartupLocation="CenterScreen" UseLayoutRounding="True" SnapsToDevicePixels="True"
        Background="{DynamicResource Bg}" Foreground="{DynamicResource Text}"
        FontFamily="Segoe UI" FontSize="13">
  <Window.Resources>
    <SolidColorBrush x:Key="Bg" Color="#0F1115"/>
    <SolidColorBrush x:Key="Surface" Color="#181B22"/>
    <SolidColorBrush x:Key="Surface2" Color="#20242D"/>
    <SolidColorBrush x:Key="Border" Color="#2B303B"/>
    <SolidColorBrush x:Key="Text" Color="#ECEFF4"/>
    <SolidColorBrush x:Key="SubText" Color="#9AA3B2"/>
    <SolidColorBrush x:Key="Accent" Color="#7C6CF0"/>
    <SolidColorBrush x:Key="Good" Color="#3DD68C"/>
    <SolidColorBrush x:Key="Bad" Color="#F0616D"/>
    <SolidColorBrush x:Key="Warn" Color="#F5B94A"/>
    <SolidColorBrush x:Key="Track" Color="#2B303B"/>
    <SolidColorBrush x:Key="Hover" Color="#262B36"/>

    <Style x:Key="Sub" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{DynamicResource SubText}"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
    </Style>
    <Style x:Key="H1" TargetType="TextBlock">
      <Setter Property="FontSize" Value="26"/><Setter Property="FontWeight" Value="Bold"/>
    </Style>
    <Style x:Key="H2" TargetType="TextBlock">
      <Setter Property="FontSize" Value="15"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Margin" Value="0,0,0,10"/>
    </Style>
    <Style x:Key="Icon" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="16"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{DynamicResource Surface}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Border}"/>
      <Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="14"/>
      <Setter Property="Padding" Value="20"/><Setter Property="Margin" Value="0,0,0,14"/>
    </Style>

    <Style x:Key="Btn" TargetType="Button">
      <Setter Property="Foreground" Value="{DynamicResource Text}"/>
      <Setter Property="Background" Value="{DynamicResource Surface2}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Border}"/>
      <Setter Property="Padding" Value="16,9"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="1" CornerRadius="10" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.85"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.7"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="BtnPrimary" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Background" Value="{DynamicResource Accent}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Accent}"/>
      <Setter Property="Foreground" Value="White"/><Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="BtnDanger" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Background" Value="{DynamicResource Bad}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Bad}"/>
      <Setter Property="Foreground" Value="White"/><Setter Property="FontWeight" Value="SemiBold"/>
    </Style>

    <Style x:Key="Nav" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{DynamicResource SubText}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,0,4"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="B" Background="Transparent" CornerRadius="10" Padding="12,10">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{DynamicResource Hover}"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="B" Property="Background" Value="{DynamicResource Surface2}"/>
                <Setter Property="Foreground" Value="{DynamicResource Text}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Choice" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{DynamicResource Text}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="B" CornerRadius="10" BorderThickness="1.5" BorderBrush="{DynamicResource Border}"
                    Background="{DynamicResource Surface2}" Padding="14,10" Margin="0,0,10,10" Width="200">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{DynamicResource SubText}"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Switch" TargetType="ToggleButton">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ToggleButton">
            <Border x:Name="T" Width="46" Height="26" CornerRadius="13" Background="{DynamicResource Track}">
              <Grid>
                <Border x:Name="On" CornerRadius="13" Background="{DynamicResource Accent}" Opacity="0"/>
                <Ellipse x:Name="K" Width="20" Height="20" Fill="White" HorizontalAlignment="Left" Margin="3,0,0,0">
                  <Ellipse.RenderTransform><TranslateTransform/></Ellipse.RenderTransform>
                </Ellipse>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Trigger.EnterActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="K" Storyboard.TargetProperty="(UIElement.RenderTransform).(TranslateTransform.X)" To="20" Duration="0:0:0.18"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation><DoubleAnimation Storyboard.TargetName="On" Storyboard.TargetProperty="Opacity" To="1" Duration="0:0:0.18"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation></Storyboard></BeginStoryboard></Trigger.EnterActions><Trigger.ExitActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="K" Storyboard.TargetProperty="(UIElement.RenderTransform).(TranslateTransform.X)" To="0" Duration="0:0:0.18"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation><DoubleAnimation Storyboard.TargetName="On" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.18"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation></Storyboard></BeginStoryboard></Trigger.ExitActions>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="T" Property="Opacity" Value="0.5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Check" TargetType="CheckBox">
      <Setter Property="Foreground" Value="{DynamicResource Text}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <StackPanel Orientation="Horizontal" Background="Transparent">
              <Border x:Name="Bx" Width="20" Height="20" CornerRadius="6" BorderThickness="1.5"
                      BorderBrush="{DynamicResource SubText}" Background="Transparent" VerticalAlignment="Center">
                <Path x:Name="Ck" Data="M1,6 L5,10 L13,1" HorizontalAlignment="Center" VerticalAlignment="Center" Stroke="White" StrokeThickness="2" Opacity="0" RenderTransformOrigin="0.5,0.5"
                      StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round">
                  <Path.RenderTransform><ScaleTransform ScaleX="0.3" ScaleY="0.3"/></Path.RenderTransform>
                </Path>
              </Border>
              <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
            </StackPanel>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Bx" Property="Background" Value="{DynamicResource Accent}"/>
                <Setter TargetName="Bx" Property="BorderBrush" Value="{DynamicResource Accent}"/>
                <Trigger.EnterActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="Ck" Storyboard.TargetProperty="Opacity" To="1" Duration="0:0:0.18"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation><DoubleAnimation Storyboard.TargetName="Ck" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleX)" To="1" Duration="0:0:0.18"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation><DoubleAnimation Storyboard.TargetName="Ck" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleY)" To="1" Duration="0:0:0.18"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation></Storyboard></BeginStoryboard></Trigger.EnterActions><Trigger.ExitActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="Ck" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.12"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation><DoubleAnimation Storyboard.TargetName="Ck" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleX)" To="0.3" Duration="0:0:0.12"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation><DoubleAnimation Storyboard.TargetName="Ck" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleY)" To="0.3" Duration="0:0:0.12"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation></Storyboard></BeginStoryboard></Trigger.ExitActions>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="SlideRepeat" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="SlideFill" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton">
        <Border Height="4" CornerRadius="2" Background="{DynamicResource Accent}" VerticalAlignment="Center"/>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="SlideThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Ellipse x:Name="E" Width="18" Height="18" Fill="{DynamicResource Accent}" Stroke="{DynamicResource Surface}" StrokeThickness="3" RenderTransformOrigin="0.5,0.5">
          <Ellipse.RenderTransform><ScaleTransform/></Ellipse.RenderTransform>
        </Ellipse>
        <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Trigger.EnterActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="E" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleX)" To="1.25" Duration="0:0:0.12"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation><DoubleAnimation Storyboard.TargetName="E" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleY)" To="1.25" Duration="0:0:0.12"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation></Storyboard></BeginStoryboard></Trigger.EnterActions><Trigger.ExitActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="E" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleX)" To="1" Duration="0:0:0.12"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation><DoubleAnimation Storyboard.TargetName="E" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleY)" To="1" Duration="0:0:0.12"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation></Storyboard></BeginStoryboard></Trigger.ExitActions></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Slider">
      <Setter Property="Height" Value="24"/><Setter Property="IsMoveToPointEnabled" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Slider">
            <Grid VerticalAlignment="Center">
              <Border Height="4" CornerRadius="2" Background="{DynamicResource Track}"/>
              <Track x:Name="PART_Track">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource SlideFill}" Command="Slider.DecreaseLarge"/></Track.DecreaseRepeatButton>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource SlideRepeat}" Command="Slider.IncreaseLarge"/></Track.IncreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource SlideThumb}"/></Track.Thumb>
              </Track>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="TextBox">
      <Setter Property="Foreground" Value="{DynamicResource Text}"/><Setter Property="CaretBrush" Value="{DynamicResource Text}"/>
      <Setter Property="Background" Value="{DynamicResource Surface2}"/><Setter Property="BorderBrush" Value="{DynamicResource Border}"/>
      <Setter Property="Padding" Value="10,8"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="10" Padding="{TemplateBinding Padding}">
              <ScrollViewer x:Name="PART_ContentHost"/>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="PasswordBox">
      <Setter Property="Foreground" Value="{DynamicResource Text}"/><Setter Property="CaretBrush" Value="{DynamicResource Text}"/>
      <Setter Property="Background" Value="{DynamicResource Surface2}"/><Setter Property="BorderBrush" Value="{DynamicResource Border}"/>
      <Setter Property="Padding" Value="10,8"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="PasswordBox">
            <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="10" Padding="{TemplateBinding Padding}">
              <ScrollViewer x:Name="PART_ContentHost"/>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="10"/><Setter Property="Background" Value="Transparent"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource SlideRepeat}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource SlideRepeat}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
                <Track.Thumb>
                  <Thumb><Thumb.Template><ControlTemplate TargetType="Thumb">
                    <Border Background="{DynamicResource Track}" CornerRadius="5" Margin="2,0"/>
                  </ControlTemplate></Thumb.Template></Thumb>
                </Track.Thumb>
              </Track>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="220"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>

    <!-- Kenar çubuğu -->
    <Border Background="{DynamicResource Surface}" BorderBrush="{DynamicResource Border}" BorderThickness="0,0,1,0">
      <DockPanel Margin="16">
        <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="4,6,0,26">
          <Image x:Name="ImgLogoSide" Width="38" Height="38" RenderOptions.BitmapScalingMode="HighQuality"/>
          <TextBlock Text="Sleepify" FontSize="21" FontWeight="Bold" VerticalAlignment="Center" Margin="12,0,0,0"/>
        </StackPanel>
        <Button x:Name="BtnTheme" DockPanel.Dock="Bottom" Style="{StaticResource Btn}">
          <StackPanel Orientation="Horizontal">
            <TextBlock x:Name="ThemeIcon" Text="&#xE706;" Style="{StaticResource Icon}" Margin="0,0,10,0"/>
            <TextBlock x:Name="ThemeText" Text="Aydınlık tema"/>
          </StackPanel>
        </Button>
        <StackPanel>
          <RadioButton x:Name="NavHome" Style="{StaticResource Nav}" GroupName="nav" IsChecked="True">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE80F;" Style="{StaticResource Icon}" Margin="0,0,12,0"/><TextBlock Text="Ana sayfa" FontWeight="SemiBold"/></StackPanel>
          </RadioButton>
          <RadioButton x:Name="NavSettings" Style="{StaticResource Nav}" GroupName="nav">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE713;" Style="{StaticResource Icon}" Margin="0,0,12,0"/><TextBlock Text="Ayarlar" FontWeight="SemiBold"/></StackPanel>
          </RadioButton>
          <RadioButton x:Name="NavApps" Style="{StaticResource Nav}" GroupName="nav">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE71D;" Style="{StaticResource Icon}" Margin="0,0,12,0"/><TextBlock Text="Uygulamalar" FontWeight="SemiBold"/></StackPanel>
          </RadioButton>
          <RadioButton x:Name="NavPhone" Style="{StaticResource Nav}" GroupName="nav">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8EA;" Style="{StaticResource Icon}" Margin="0,0,12,0"/><TextBlock Text="Telefon" FontWeight="SemiBold"/></StackPanel>
          </RadioButton>
          <RadioButton x:Name="NavInfo" Style="{StaticResource Nav}" GroupName="nav">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE946;" Style="{StaticResource Icon}" Margin="0,0,12,0"/><TextBlock Text="Bilgilendirme" FontWeight="SemiBold"/></StackPanel>
          </RadioButton>
        </StackPanel>
      </DockPanel>
    </Border>

    <Grid Grid.Column="1">
      <!-- ============ ANA SAYFA ============ -->
      <ScrollViewer x:Name="PgHome" VerticalScrollBarVisibility="Auto">
        <StackPanel Margin="30,26,30,26">
          <TextBlock Text="Ana sayfa" Style="{StaticResource H1}"/>
          <TextBlock Style="{StaticResource Sub}" Margin="0,4,0,20" Text="İndirmelerin sürerken ekranı kapat, bilgisayarı düşük güçte çalışır halde bırak."/>

          <Border Style="{StaticResource Card}">
            <Grid>
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
              <StackPanel>
                <StackPanel Orientation="Horizontal">
                  <Ellipse x:Name="Dot" Width="14" Height="14" Fill="{DynamicResource SubText}" VerticalAlignment="Center"/>
                  <TextBlock x:Name="TxtState" Text="Kapalı" FontSize="22" FontWeight="Bold" Margin="12,0,0,0"/>
                </StackPanel>
                <TextBlock x:Name="TxtDetail" Style="{StaticResource Sub}" Margin="26,6,16,0" Text="Bilgisayar normal güç ayarlarında."/>
                <TextBlock x:Name="TxtSpeed" Style="{StaticResource Sub}" Margin="26,4,16,0" Visibility="Collapsed"/>
              </StackPanel>
              <Button x:Name="BtnToggle" Grid.Column="1" Style="{StaticResource BtnPrimary}" Padding="26,14" FontSize="14" VerticalAlignment="Center">
                <StackPanel Orientation="Horizontal">
                  <TextBlock x:Name="ToggleIcon" Text="&#xE768;" Style="{StaticResource Icon}" Margin="0,0,10,0"/>
                  <TextBlock x:Name="ToggleText" Text="Başlat"/>
                </StackPanel>
              </Button>
            </Grid>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="Şu anki ayarlar" Style="{StaticResource H2}"/>
              <WrapPanel x:Name="WpSummary"/>
              <TextBlock x:Name="TxtLock" Style="{StaticResource Sub}" Margin="0,10,0,0" Visibility="Collapsed"
                         Text="Sleepify çalışırken ayarlar kilitlidir. Değiştirmek için önce durdur."/>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="Canlı kayıt" Style="{StaticResource H2}"/>
              <TextBox x:Name="TxtLog" IsReadOnly="True" Height="190" FontFamily="Consolas" FontSize="12"
                       VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" TextWrapping="NoWrap"/>
            </StackPanel>
          </Border>

          <StackPanel Orientation="Horizontal">
            <Button x:Name="BtnRestore" Style="{StaticResource Btn}">
              <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE777;" Style="{StaticResource Icon}" Margin="0,0,8,0"/><TextBlock Text="Acil geri yükle"/></StackPanel>
            </Button>
            <TextBlock Style="{StaticResource Sub}" VerticalAlignment="Center" Margin="14,0,0,0" MaxWidth="460"
                       Text="Pencereyi kapatsan bile Sleepify arka planda çalışmaya devam eder."/>
          </StackPanel>
        </StackPanel>
      </ScrollViewer>

      <!-- ============ AYARLAR ============ -->
      <ScrollViewer x:Name="PgSettings" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
        <StackPanel x:Name="SettingsRoot" Margin="30,26,30,26">
          <TextBlock Text="Ayarlar" Style="{StaticResource H1}"/>
          <TextBlock Style="{StaticResource Sub}" Margin="0,4,0,20" Text="Değişiklikler otomatik kaydedilir ve bir sonraki başlatmada geçerli olur."/>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="Hazır profiller" Style="{StaticResource H2}"/>
              <StackPanel Orientation="Horizontal">
                <Button x:Name="PrBalanced" Style="{StaticResource Btn}" Margin="0,0,10,0" Content="Dengeli"/>
                <Button x:Name="PrSaver" Style="{StaticResource Btn}" Margin="0,0,10,0" Content="Maksimum tasarruf"/>
                <Button x:Name="PrFast" Style="{StaticResource Btn}" Content="Hızlı indirme"/>
              </StackPanel>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="İndirmeler bitince ne yapılsın?" Style="{StaticResource H2}"/>
              <WrapPanel>
                <RadioButton x:Name="RbNone" GroupName="fin" Style="{StaticResource Choice}">
                  <StackPanel><TextBlock Text="Hiçbir şey yapma" FontWeight="SemiBold"/><TextBlock Style="{StaticResource Sub}" FontSize="12" Text="Düşük güçte kalır, sen kapatırsın."/></StackPanel>
                </RadioButton>
                <RadioButton x:Name="RbSleep" GroupName="fin" Style="{StaticResource Choice}">
                  <StackPanel><TextBlock Text="Uykuya geç" FontWeight="SemiBold"/><TextBlock Style="{StaticResource Sub}" FontSize="12" Text="Ayarlar geri alınır, sonra uyur."/></StackPanel>
                </RadioButton>
                <RadioButton x:Name="RbHib" GroupName="fin" Style="{StaticResource Choice}">
                  <StackPanel><TextBlock Text="Hazırda beklet" FontWeight="SemiBold"/><TextBlock Style="{StaticResource Sub}" FontSize="12" Text="Donanım destekliyorsa çalışır."/></StackPanel>
                </RadioButton>
                <RadioButton x:Name="RbShut" GroupName="fin" Style="{StaticResource Choice}">
                  <StackPanel><TextBlock Text="Bilgisayarı kapat" FontWeight="SemiBold"/><TextBlock Style="{StaticResource Sub}" FontSize="12" Text="60 sn uyarı verir (iptal: shutdown /a)."/></StackPanel>
                </RadioButton>
              </WrapPanel>
              <StackPanel x:Name="PnlIdle" Margin="0,8,0,0">
                <TextBlock Style="{StaticResource Sub}" Margin="0,0,0,10" Text="İndirmenin bittiğine ağ trafiğine bakarak karar verilir. Bu bir tahmindir; emin değilsen 'Hiçbir şey yapma' seç."/>
                <Grid Margin="0,0,0,10">
                  <Grid.ColumnDefinitions><ColumnDefinition Width="230"/><ColumnDefinition Width="*"/><ColumnDefinition Width="90"/></Grid.ColumnDefinitions>
                  <TextBlock Text="Ağ şu kadar süre boşta kalırsa" VerticalAlignment="Center"/>
                  <Slider x:Name="SldIdleMin" Grid.Column="1" Minimum="3" Maximum="240" TickFrequency="1" IsSnapToTickEnabled="True"/>
                  <TextBlock Grid.Column="2" HorizontalAlignment="Right" VerticalAlignment="Center" FontWeight="SemiBold" Text="{Binding Value, ElementName=SldIdleMin, StringFormat={}{0:0} dk}"/>
                </Grid>
                <Grid>
                  <Grid.ColumnDefinitions><ColumnDefinition Width="230"/><ColumnDefinition Width="*"/><ColumnDefinition Width="90"/></Grid.ColumnDefinitions>
                  <TextBlock Text="'Boşta' sayılma hızı eşiği" VerticalAlignment="Center"/>
                  <Slider x:Name="SldIdleKb" Grid.Column="1" Minimum="10" Maximum="1000" TickFrequency="10" IsSnapToTickEnabled="True"/>
                  <TextBlock Grid.Column="2" HorizontalAlignment="Right" VerticalAlignment="Center" FontWeight="SemiBold" Text="{Binding Value, ElementName=SldIdleKb, StringFormat={}{0:0} KB/sn}"/>
                </Grid>
              </StackPanel>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="Güç ve performans" Style="{StaticResource H2}"/>
              <Grid Margin="0,0,0,14">
                <Grid.ColumnDefinitions><ColumnDefinition Width="230"/><ColumnDefinition Width="*"/><ColumnDefinition Width="90"/></Grid.ColumnDefinitions>
                <StackPanel><TextBlock Text="Ekran kapanma süresi"/><TextBlock Style="{StaticResource Sub}" FontSize="12" Text="Hareketsizlikten sonra"/></StackPanel>
                <Slider x:Name="SldDisp" Grid.Column="1" Minimum="1" Maximum="60" TickFrequency="1" IsSnapToTickEnabled="True"/>
                <TextBlock Grid.Column="2" HorizontalAlignment="Right" VerticalAlignment="Center" FontWeight="SemiBold" Text="{Binding Value, ElementName=SldDisp, StringFormat={}{0:0} dk}"/>
              </Grid>
              <Grid Margin="0,0,0,14">
                <Grid.ColumnDefinitions><ColumnDefinition Width="230"/><ColumnDefinition Width="*"/><ColumnDefinition Width="90"/></Grid.ColumnDefinitions>
                <StackPanel><TextBlock Text="İşlemci üst sınırı"/><TextBlock Style="{StaticResource Sub}" FontSize="12" Text="Düşük = daha az güç, daha yavaş"/></StackPanel>
                <Slider x:Name="SldCpu" Grid.Column="1" Minimum="30" Maximum="100" TickFrequency="5" IsSnapToTickEnabled="True"/>
                <TextBlock Grid.Column="2" HorizontalAlignment="Right" VerticalAlignment="Center" FontWeight="SemiBold" Text="{Binding Value, ElementName=SldCpu, StringFormat={}{0:0}%}"/>
              </Grid>
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="230"/><ColumnDefinition Width="*"/><ColumnDefinition Width="90"/></Grid.ColumnDefinitions>
                <StackPanel><TextBlock Text="Enerji tercihi (EPP)"/><TextBlock Style="{StaticResource Sub}" FontSize="12" Text="0 = performans, 100 = tasarruf"/></StackPanel>
                <Slider x:Name="SldEpp" Grid.Column="1" Minimum="0" Maximum="100" TickFrequency="5" IsSnapToTickEnabled="True"/>
                <TextBlock Grid.Column="2" HorizontalAlignment="Right" VerticalAlignment="Center" FontWeight="SemiBold" Text="{Binding Value, ElementName=SldEpp, StringFormat={}{0:0}}"/>
              </Grid>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="Davranış" Style="{StaticResource H2}"/>
              <Grid Margin="0,0,0,14">
                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                <StackPanel><TextBlock Text="Diğer uygulamaları sınırla" FontWeight="SemiBold"/><TextBlock Style="{StaticResource Sub}" Text="İndirme dışındaki uygulamalar Verimlilik Moduna ve düşük önceliğe alınır. Hiçbiri zorla kapatılmaz."/></StackPanel>
                <ToggleButton x:Name="SwLimit" Grid.Column="1" Style="{StaticResource Switch}"/>
              </Grid>
              <Grid Margin="0,0,0,14">
                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                <StackPanel><TextBlock Text="İşlemci turbo/boost'u kapat" FontWeight="SemiBold"/><TextBlock Style="{StaticResource Sub}" Text="Isıyı ve gücü düşürür. Donanım desteklemiyorsa atlanır."/></StackPanel>
                <ToggleButton x:Name="SwBoost" Grid.Column="1" Style="{StaticResource Switch}"/>
              </Grid>
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                <StackPanel><TextBlock Text="Kapak kapanınca hiçbir şey yapma" FontWeight="SemiBold"/><TextBlock Style="{StaticResource Sub}" Text="Sadece laptoplar için. Kapalı laptopu havalandırması olmayan yerde çalıştırma, ısınabilir."/></StackPanel>
                <ToggleButton x:Name="SwLid" Grid.Column="1" Style="{StaticResource Switch}"/>
              </Grid>
              <Grid Margin="0,14,0,0">
                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                <StackPanel><TextBlock Text="Sleepify açıkken ekranı karart" FontWeight="SemiBold"/><TextBlock x:Name="TxtDarkInfo" Style="{StaticResource Sub}" TextWrapping="Wrap"/></StackPanel>
                <ToggleButton x:Name="SwDark" Grid.Column="1" Style="{StaticResource Switch}"/>
              </Grid>
            </StackPanel>
          </Border>
        </StackPanel>
      </ScrollViewer>

      <!-- ============ UYGULAMALAR ============ -->
      <ScrollViewer x:Name="PgApps" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
        <StackPanel x:Name="AppsRoot" Margin="30,26,30,26">
          <TextBlock Text="Korunan uygulamalar" Style="{StaticResource H1}"/>
          <TextBlock Style="{StaticResource Sub}" Margin="0,4,0,20" Text="İşaretli uygulamalara ve onların alt işlemlerine dokunulmaz; indirmeleri tam hızda devam eder."/>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <DockPanel Margin="0,0,0,12">
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
                  <Button x:Name="BtnAll" Style="{StaticResource Btn}" Padding="12,6" Margin="0,0,8,0" Content="Hepsi"/>
                  <Button x:Name="BtnNone" Style="{StaticResource Btn}" Padding="12,6" Content="Hiçbiri"/>
                </StackPanel>
                <TextBlock Text="Bilinen indirme uygulamaları" Style="{StaticResource H2}" Margin="0"/>
              </DockPanel>
              <WrapPanel x:Name="WpKnown"/>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="Listede olmayan uygulamalar" Style="{StaticResource H2}"/>
              <TextBlock Style="{StaticResource Sub}" Margin="0,0,0,12" Text="İndirme yapan ama yukarıda olmayan bir program varsa, açıkken taratıp seç ya da işlem adını elle yaz."/>
              <Button x:Name="BtnScan" Style="{StaticResource Btn}" HorizontalAlignment="Left" Content="Açık uygulamaları tara"/>
              <WrapPanel x:Name="WpRunning" Margin="0,12,0,0"/>
              <TextBlock Text="Elle ekle (işlem adı, virgülle ayır, .exe olmadan)" Style="{StaticResource Sub}" Margin="0,14,0,6"/>
              <TextBox x:Name="TbExtra"/>
            </StackPanel>
          </Border>
        </StackPanel>
      </ScrollViewer>

      <!-- ============ TELEFON ============ -->
      <ScrollViewer x:Name="PgPhone" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
        <StackPanel Margin="30,26,30,26">
          <TextBlock Text="Telefon erişimi" Style="{StaticResource H1}"/>
          <TextBlock Style="{StaticResource Sub}" Margin="0,4,0,20" Text="Telefondan indirmelerini izle ve PC'yi hazır düğmelerle kontrol et. Sunucu arka planda çalışır, bu pencereyi kapatsan da sürer."/>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                <StackPanel>
                  <TextBlock Text="Telefon erişimini aç" FontWeight="SemiBold" FontSize="15"/>
                  <TextBlock x:Name="TxtPhoneState" Style="{StaticResource Sub}" Text="Kapalı"/>
                </StackPanel>
                <ToggleButton x:Name="SwPhone" Grid.Column="1" Style="{StaticResource Switch}"/>
              </Grid>
              <Button x:Name="BtnRestartSrv" Style="{StaticResource Btn}" Content="Siteyi yeniden başlat" HorizontalAlignment="Left" Margin="0,12,0,0"/>
              <TextBlock x:Name="TxtPhoneMsg" Style="{StaticResource Sub}" Margin="0,10,0,0" Visibility="Collapsed"/>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="Telefonda açılacak adres" Style="{StaticResource H2}"/>
              <TextBlock Style="{StaticResource Sub}" Margin="0,0,0,8" Text="Telefon ve PC aynı Wi-Fi'deyken bu adresi telefonun tarayıcısında aç. İstersen sayfayı ana ekrana ekle. Başka ağdan bağlanmak için PC ve telefona Tailscale kur; 100.x ile başlayan adres onun adresidir."/>
              <TextBox x:Name="TxtAddrs" IsReadOnly="True" FontFamily="Consolas" TextWrapping="Wrap" MinHeight="40"/>
              <Button x:Name="BtnCopyAddr" Style="{StaticResource Btn}" HorizontalAlignment="Left" Margin="0,10,0,0" Content="İlk adresi kopyala"/>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="PIN" Style="{StaticResource H2}"/>
              <TextBlock x:Name="TxtPinInfo" Style="{StaticResource Sub}" Margin="0,0,0,8"/>
              <StackPanel Orientation="Horizontal">
                <PasswordBox x:Name="PbPin" Width="220" MaxLength="32"/>
                <Button x:Name="BtnSavePin" Style="{StaticResource Btn}" Margin="10,0,0,0" Content="PIN'i kaydet"/>
              </StackPanel>
              <TextBlock Style="{StaticResource Sub}" Margin="0,8,0,0" Text="En az 6 karakter. 5 yanlış denemede 5 dakika kilitlenir; indirmeleri durdurma ve kapatma gibi işlemlerde PIN tekrar sorulur."/>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="Port ve otomatik başlatma" Style="{StaticResource H2}"/>
              <StackPanel Orientation="Horizontal">
                <TextBox x:Name="TbPort" Width="100"/>
                <Button x:Name="BtnSavePort" Style="{StaticResource Btn}" Margin="10,0,0,0" Content="Portu kaydet"/>
              </StackPanel>
              <CheckBox x:Name="CkAutoStart" Style="{StaticResource Check}" Margin="0,14,0,0" Content="Windows'a giriş yapınca telefon sunucusunu otomatik başlat"/>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="İndirme takip yöntemi" Style="{StaticResource H2}"/>
              <WrapPanel>
                <RadioButton x:Name="RbClassic" GroupName="track" Style="{StaticResource Choice}">
                  <StackPanel><TextBlock Text="Klasik indirme takibi (varsayılan)" FontWeight="SemiBold" TextWrapping="Wrap"/><TextBlock Style="{StaticResource Sub}" FontSize="12" TextWrapping="Wrap" Text="Desteklenen uygulamaların indirme kayıtlarını okur."/></StackPanel>
                </RadioButton>
                <RadioButton x:Name="RbOcr" GroupName="track" Style="{StaticResource Choice}">
                  <StackPanel><TextBlock Text="OCR indirme takibi" FontWeight="SemiBold" TextWrapping="Wrap"/><TextBlock Style="{StaticResource Sub}" FontSize="12" TextWrapping="Wrap" Text="Seçtiğin pencerede çizdiğin alandaki yüzdeyi 10 saniyede bir okur. Telefona yalnızca sonuç gider, görüntü kaydedilmez."/></StackPanel>
                </RadioButton>
              </WrapPanel>
              <TextBlock x:Name="TxtOcrInfo" Style="{StaticResource Sub}" TextWrapping="Wrap" Margin="0,0,0,8"/>
              <Button x:Name="BtnOcrArea" Style="{StaticResource Btn}" HorizontalAlignment="Left" Content="Pencereyi ve alanı yeniden seç"/>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="qBittorrent (isteğe bağlı)" Style="{StaticResource H2}"/>
              <TextBlock Style="{StaticResource Sub}" Margin="0,0,0,10" Text="Torrent ilerlemesini görmek için qBittorrent'te Seçenekler > Web Arayüzü'nü aç ve bilgileri buraya yaz. Parola yalnızca bu Windows kullanıcısının çözebileceği şekilde saklanır."/>
              <TextBox x:Name="TbQbUrl" Margin="0,0,0,8"/>
              <StackPanel Orientation="Horizontal">
                <TextBox x:Name="TbQbUser" Width="180" Margin="0,0,8,0"/>
                <PasswordBox x:Name="PbQb" Width="180" MaxLength="64"/>
                <Button x:Name="BtnSaveQb" Style="{StaticResource Btn}" Margin="10,0,0,0" Content="Kaydet"/>
              </StackPanel>
              <TextBlock Style="{StaticResource Sub}" Margin="0,6,0,0" Text="Kutular sırasıyla: adres, kullanıcı adı, parola."/>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="Telefondan yapılan işlemler" Style="{StaticResource H2}"/>
              <TextBox x:Name="TxtPhoneLog" IsReadOnly="True" Height="140" FontFamily="Consolas" FontSize="12"
                       VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" TextWrapping="NoWrap"/>
            </StackPanel>
          </Border>
        </StackPanel>
      </ScrollViewer>

      <!-- ============ BİLGİLENDİRME ============ -->
      <ScrollViewer x:Name="PgInfo" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
        <StackPanel Margin="30,26,30,26">
          <TextBlock Text="Bilgilendirme" Style="{StaticResource H1}"/>
          <TextBlock Style="{StaticResource Sub}" Margin="0,4,0,20" Text="Sleepify nedir, nasıl çalışır, nelere dikkat etmelisin?"/>

          <Border Style="{StaticResource Card}">
            <StackPanel Orientation="Horizontal">
              <Image x:Name="ImgLogoInfo" Width="64" Height="64" RenderOptions.BitmapScalingMode="HighQuality"/>
              <StackPanel Margin="16,0,0,0" VerticalAlignment="Center">
                <TextBlock Text="Sleepify  ·  Sürüm 1.3" FontSize="18" FontWeight="Bold"/>
                <Border CornerRadius="8" Background="{DynamicResource Surface2}" Padding="10,4" Margin="0,6,0,0" HorizontalAlignment="Left">
                  <TextBlock Text="Yapay zekâ ile geliştirildi" FontWeight="SemiBold" Foreground="{DynamicResource Accent}"/>
                </Border>
              </StackPanel>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="Ne işe yarar?" Style="{StaticResource H2}"/>
              <TextBlock Style="{StaticResource Sub}" Text="Büyük bir indirme yaparken bilgisayarın başında beklemek zorunda kalmazsın. Sleepify ekranı kapatır, bilgisayarı normal masaüstü kullanımından daha az enerji harcayacak şekilde ayarlar ve indirmelerin (Steam, Epic, Xbox, Microsoft Store, tarayıcılar, IDM, torrent istemcileri vb.) devam etmesine izin verir. Başka bir hesaba geçsen de indirme yapan uygulamalar çalışmaya devam eder."/>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="Nasıl çalışır?" Style="{StaticResource H2}"/>
              <TextBlock Style="{StaticResource Sub}" TextWrapping="Wrap" LineHeight="21"
                         Text="1.  Mevcut güç planının geçici bir kopyası oluşturulur; orijinal plana dokunulmaz.&#x0A;2.  Otomatik uyku ve hazırda bekletme kapatılır, ekran kısa sürede kapanır.&#x0A;3.  İşlemci üst sınırı düşürülür, turbo kapatılır, Wi-Fi bağlantısı kopmasın diye maksimum performansa alınır.&#x0A;4.  İndirme uygulamaları korunur; diğer uygulamalar Verimlilik Moduna alınır. Hiçbir işlem zorla kapatılmaz.&#x0A;5.  Durdurunca her şey geri yüklenir. Pencere kapansa, program çökse ya da bilgisayar yeniden başlasa bile güvenlik ağları ayarları geri alır."/>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="Gerçek uyku değildir" Style="{StaticResource H2}"/>
              <TextBlock Style="{StaticResource Sub}" Text="Sleepify'da bilgisayar aslında uyanıktır: ekran kapalıdır ama işlemci, ağ ve disk çalışır, fanlar dönebilir. Güç tüketimi gerçek uykudan yüksek, normal kullanımdan düşüktür. Windows'un 'Away Mode' hilesi kullanılmaz. Ne kadar tasarruf edeceği bilgisayarına ve indirme hızına bağlıdır; tasarruf miktarı ölçülmemiştir, bu yüzden rakam vaat edilmez."/>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="Yapay zekâ hakkında" Style="{StaticResource H2}"/>
              <TextBlock Style="{StaticResource Sub}" Text="Bu uygulamanın arayüzü ve kodu yapay zekâ (Claude, Anthropic) yardımıyla yazıldı; arkada çalışan güç motoru (Sleep Mode 3.0) da yapay zekâ ile hazırlanmıştı. Yapay zekâ hata yapabilir. Uygulama (özellikle telefon erişimi) gerçek bir Windows 11 bilgisayarda kapsamlı test edilmedi, bu yüzden önemli bir indirmeye güvenmeden önce 10-15 dakikalık kısa bir deneme yap ve ekran kapalıyken indirmenin ilerlediğini sonradan doğrula."/>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="Telefon erişimi nasıl çalışır?" Style="{StaticResource H2}"/>
              <TextBlock Style="{StaticResource Sub}" LineHeight="21"
                         Text="•  PC'de küçük bir sunucu çalışır; telefonun tarayıcısı o adrese bağlanır. İnternet üzerinde bir sunucu, hesap ya da bulut kullanılmaz.&#x0A;•  Erişim PIN ile korunur. Aynı Wi-Fi'de trafik şifrelenmez (http); bu yüzden herkese açık Wi-Fi'de kullanma. Farklı ağdan bağlanmak için Tailscale (şifreli) öneririz; modemde port açma.&#x0A;•  Telefondan yalnızca hazır işlemler yapılır: Sleepify'ı başlat/durdur, indirmeleri durdur, kapat. Serbest komut ya da uzak masaüstü yoktur.&#x0A;•  'İndirmeleri durdur' uygulamalara nazik bir kapatma isteği gönderir; indirmeyi silmez, zorla kapatmaz. Tarayıcılara dokunmaz.&#x0A;•  İlerleme Steam, qBittorrent, Epic, Xbox/Store ve tarayıcı indirmeleri için okunur. Epic ve tarayıcıda değerler tahminidir, bazı uygulamalar ilerleme paylaşmaz. Kalan süre her zaman bir tahmindir.&#x0A;•  PC kapalıysa ya da uykudaysa telefon ulaşamaz. Windows hesabın açık kalmalı ('Oturumu kapat' yapma)."/>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="Garanti edilemeyenler" Style="{StaticResource H2}"/>
              <TextBlock Style="{StaticResource Sub}" LineHeight="21"
                         Text="•  İndirmenin kesintisiz süreceği hiçbir koşulda garanti edilemez (sunucu kesintisi, Wi-Fi kopması, uygulamanın kendi zamanlayıcısı, Windows Update yeniden başlatması, aşırı ısınma, laptop bataryasının bitmesi).&#x0A;•  Hesaptan çıkış yaparsan (oturumu kapatırsan) indirme durur. Hesabı değiştirirken 'Oturumu kapat' yerine 'Kullanıcı değiştir' kullan.&#x0A;•  Modern Bekleme (S0) olan laptoplarda Windows ekran kapalıyken uygulamaları kısıtlayabilir.&#x0A;•  OEM güç yöneticisi, VPN veya antivirüs güç planını değiştirirse sonuç farklı olabilir.&#x0A;•  Bitiş eylemi (uyku / kapat) ağ trafiğine bakan bir tahmindir; Steam/Epic diske yazarken ağ sessiz kalabilir."/>
            </StackPanel>
          </Border>

          <Border Style="{StaticResource Card}">
            <StackPanel>
              <TextBlock Text="Dosyalar ve araçlar" Style="{StaticResource H2}"/>
              <TextBlock x:Name="TxtPaths" Style="{StaticResource Sub}" Margin="0,0,0,12"/>
              <StackPanel Orientation="Horizontal">
                <Button x:Name="BtnOpenLog" Style="{StaticResource Btn}" Margin="0,0,10,0" Content="Kayıt klasörünü aç"/>
                <Button x:Name="BtnShortcut" Style="{StaticResource Btn}" Content="Masaüstü kısayolu oluştur"/>
              </StackPanel>
            </StackPanel>
          </Border>
        </StackPanel>
      </ScrollViewer>
    </Grid>
  </Grid>
</Window>
'@

$reader = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
$Win = [Windows.Markup.XamlReader]::Load($reader)
$Win.Dispatcher.Add_UnhandledException({
        param($sender, $e)
        Write-Err $e.Exception.ToString()
        $e.Handled = $true
        if (-not $Script:ErrShown) {
            $Script:ErrShown = $true
            Show-Error ("Bir hata oluştu (uygulama çalışmaya devam ediyor):`n`n" + $e.Exception.Message + "`n`nKayıt: " + $Script:ErrLog)
        }
    })
function N([string]$n) { $Win.FindName($n) }
foreach ($n in 'BtnTheme', 'ThemeIcon', 'ThemeText', 'NavHome', 'NavSettings', 'NavApps', 'NavInfo', 'PgHome', 'PgSettings', 'PgApps', 'PgInfo',
    'Dot', 'TxtState', 'TxtDetail', 'TxtSpeed', 'BtnToggle', 'ToggleIcon', 'ToggleText', 'WpSummary', 'TxtLock', 'TxtLog', 'BtnRestore',
    'PrBalanced', 'PrSaver', 'PrFast', 'RbNone', 'RbSleep', 'RbHib', 'RbShut', 'PnlIdle', 'SldIdleMin', 'SldIdleKb', 'SldDisp', 'SldCpu', 'SldEpp',
    'SwLimit', 'SwBoost', 'SwLid', 'SettingsRoot', 'AppsRoot', 'BtnAll', 'BtnNone', 'WpKnown', 'BtnScan', 'WpRunning', 'TbExtra',
    'TxtPaths', 'BtnOpenLog', 'BtnShortcut', 'ImgLogoSide', 'ImgLogoInfo',
    'NavPhone', 'PgPhone', 'TxtPhoneState', 'SwPhone', 'BtnRestartSrv', 'TxtPhoneMsg', 'TxtAddrs', 'BtnCopyAddr', 'TxtPinInfo', 'PbPin', 'BtnSavePin',
    'SwDark', 'TxtDarkInfo', 'RbClassic', 'RbOcr', 'TxtOcrInfo', 'BtnOcrArea',
    'TbPort', 'BtnSavePort', 'CkAutoStart', 'TbQbUrl', 'TbQbUser', 'PbQb', 'BtnSaveQb', 'TxtPhoneLog') { Set-Variable -Name $n -Value (N $n) -Scope Script }

try {
    $Win.Icon = [Windows.Media.Imaging.BitmapFrame]::Create([Uri]$Script:IconFile)
    $big = $Win.Icon.Decoder.Frames | Sort-Object PixelWidth -Descending | Select-Object -First 1
    $ImgLogoSide.Source = $big; $ImgLogoInfo.Source = $big
}
catch { }
$TxtPaths.Text = "Kayıt dosyası: $Script:LogFile`nSleepify ayarları: $Script:SettingsFile`nMotor: $Script:Engine"

# ------------------------------------------------------------------------------
#  TEMA
# ------------------------------------------------------------------------------
$Script:Themes = @{
    Dark  = @{ Bg = '#0F1115'; Surface = '#181B22'; Surface2 = '#20242D'; Border = '#2B303B'; Text = '#ECEFF4'; SubText = '#9AA3B2'; Accent = '#7C6CF0'; Good = '#3DD68C'; Bad = '#F0616D'; Warn = '#F5B94A'; Track = '#343A47'; Hover = '#262B36' }
    Light = @{ Bg = '#F3F4F9'; Surface = '#FFFFFF'; Surface2 = '#EEF0F6'; Border = '#E0E3EC'; Text = '#151823'; SubText = '#5F6879'; Accent = '#5B4BDB'; Good = '#12A15F'; Bad = '#D9384A'; Warn = '#C98A0B'; Track = '#D3D7E3'; Hover = '#E6E9F2' }
}
Add-Type -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int val, int size);' -Name Dwm -Namespace Sleepify -ErrorAction SilentlyContinue

function Set-Theme([string]$name) {
    $t = $Script:Themes[$name]
    foreach ($k in $t.Keys) {
        $col = [Windows.Media.Color][Windows.Media.ColorConverter]::ConvertFromString($t[$k])
        $br = [Windows.Media.SolidColorBrush]::new($col)
        $Win.Resources.Remove($k)
        $Win.Resources.Add($k, [object]$br)
    }
    $Script:Cfg['Theme'] = $name
    if ($name -eq 'Dark') { $ThemeIcon.Text = [string][char]0xE706; $ThemeText.Text = 'Aydınlık tema' }
    else { $ThemeIcon.Text = [string][char]0xE708; $ThemeText.Text = 'Koyu tema' }
    try {
        $h = (New-Object Windows.Interop.WindowInteropHelper($Win)).Handle
        if ($h -ne [IntPtr]::Zero) {
            $v = $(if ($name -eq 'Dark') { 1 } else { 0 })
            [void][Sleepify.Dwm]::DwmSetWindowAttribute($h, 20, [ref]$v, 4)
        }
    }
    catch { }
    Refresh-Summary
    Set-StatusVisual
}
$Win.Add_SourceInitialized({ Set-Theme $Script:Cfg['Theme'] })
$BtnTheme.Add_Click({
        $n = $(if ($Script:Cfg['Theme'] -eq 'Dark') { 'Light' } else { 'Dark' })
        Set-Theme $n; Save-Settings
    })

# ------------------------------------------------------------------------------
#  SAYFA GEZİNME
# ------------------------------------------------------------------------------
# Animasyonlar yalnızca görünümü oynatır; ayar değerlerine dokunmaz.
function Start-Anim($target, $prop, [double]$from, [double]$to, [int]$ms = 220) {
    if (-not [Windows.SystemParameters]::ClientAreaAnimation) { return }
    $an = [Windows.Media.Animation.DoubleAnimation]::new($from, $to, [Windows.Duration]::new([TimeSpan]::FromMilliseconds($ms)))
    $ease = [Windows.Media.Animation.CubicEase]::new(); $ease.EasingMode = 'EaseOut'
    $an.EasingFunction = $ease; $an.FillBehavior = 'Stop'
    $target.BeginAnimation($prop, $an)
}
function Set-Dim($el, [double]$to) {
    $from = $el.Opacity; $el.Opacity = $to
    if ($from -ne $to -and $el.IsVisible) { Start-Anim $el ([Windows.UIElement]::OpacityProperty) $from $to }
}
$Script:PageIndex = 0
function Show-Page($page) {
    $pages = @($PgHome, $PgSettings, $PgApps, $PgPhone, $PgInfo)
    $i = [array]::IndexOf($pages, $page)
    $dir = $(if ($i -ge $Script:PageIndex) { 1 } else { -1 })
    $Script:PageIndex = $i
    foreach ($p in $pages) { $p.Visibility = 'Collapsed' }
    $page.Visibility = 'Visible'
    $tt = [Windows.Media.TranslateTransform]::new(); $page.RenderTransform = $tt
    Start-Anim $tt ([Windows.Media.TranslateTransform]::XProperty) (36 * $dir) 0
    Start-Anim $page ([Windows.UIElement]::OpacityProperty) 0 1
}
# Ayar çubukları: değer anında değişir, düğme ve dolgu eski yerinden kayarak gelir.
foreach ($sld in $SldIdleMin, $SldIdleKb, $SldDisp, $SldCpu, $SldEpp) {
    $sld.Add_ValueChanged({
            param($src, $e)
            try {
                if (-not $src.IsVisible) { return }
                $track = $src.Template.FindName('PART_Track', $src)
                if ($null -eq $track -or $track.Thumb.IsDragging) { return }
                $range = $src.Maximum - $src.Minimum
                $usable = $track.ActualWidth - $track.Thumb.ActualWidth
                $half = $track.Thumb.ActualWidth / 2
                $oldW = $usable * ($e.OldValue - $src.Minimum) / $range + $half
                $newW = $usable * ($e.NewValue - $src.Minimum) / $range + $half
                $tt = [Windows.Media.TranslateTransform]::new(); $track.Thumb.RenderTransform = $tt
                Start-Anim $tt ([Windows.Media.TranslateTransform]::XProperty) ($oldW - $newW) 0
                $sc = [Windows.Media.ScaleTransform]::new(); $track.DecreaseRepeatButton.RenderTransform = $sc
                Start-Anim $sc ([Windows.Media.ScaleTransform]::ScaleXProperty) ($oldW / $newW) 1
            }
            catch { }
        })
}
$NavHome.Add_Checked({ Show-Page $PgHome })
$NavSettings.Add_Checked({ Show-Page $PgSettings })
$NavApps.Add_Checked({ Show-Page $PgApps })
$NavPhone.Add_Checked({ Show-Page $PgPhone; Update-PhoneUi })
$NavInfo.Add_Checked({ Show-Page $PgInfo })

# ------------------------------------------------------------------------------
#  AYAR KONTROLLERİ <-> $Cfg
# ------------------------------------------------------------------------------
$Script:Loading = $true
$Script:KnownChecks = @{}
foreach ($label in $Script:Known.Keys) {
    $cb = New-Object Windows.Controls.CheckBox
    $cb.Content = $label
    $cb.Style = $Win.Resources['Check']
    $cb.Width = 250; $cb.Margin = '0,0,0,10'
    $cb.Add_Click({ if (-not $Script:Loading) { Read-Controls; Save-Settings } })
    [void]$WpKnown.Children.Add($cb)
    $Script:KnownChecks[$label] = $cb
}
$Script:RunningChecks = @()

function Write-Controls {
    $Script:Loading = $true
    switch ($Script:Cfg['FinishAction']) { 'Sleep' { $RbSleep.IsChecked = $true } 'Hibernate' { $RbHib.IsChecked = $true } 'Shutdown' { $RbShut.IsChecked = $true } default { $RbNone.IsChecked = $true } }
    $SldIdleMin.Value = [double]$Script:Cfg['IdleMinutes']; $SldIdleKb.Value = [double]$Script:Cfg['IdleKBps']
    $SldDisp.Value = [double]$Script:Cfg['DisplayOff']; $SldCpu.Value = [double]$Script:Cfg['CpuMax']; $SldEpp.Value = [double]$Script:Cfg['Epp']
    $SwLimit.IsChecked = [bool]$Script:Cfg['LimitOthers']; $SwBoost.IsChecked = [bool]$Script:Cfg['DisableBoost']; $SwLid.IsChecked = [bool]$Script:Cfg['LidNothing']
    $SwDark.IsChecked = [bool]$Script:Cfg['DarkScreen']
    $un = @($Script:Cfg['Unprotected'])
    foreach ($label in $Script:Known.Keys) { $Script:KnownChecks[$label].IsChecked = ($un -notcontains $label) }
    $TbExtra.Text = [string]$Script:Cfg['ExtraProtect']
    $PnlIdle.IsEnabled = (-not $RbNone.IsChecked)
    Set-Dim $PnlIdle $(if ($RbNone.IsChecked) { 0.45 } else { 1 })
    $Script:Loading = $false
}

function Read-Controls {
    $fa = 'None'
    if ($RbSleep.IsChecked) { $fa = 'Sleep' } elseif ($RbHib.IsChecked) { $fa = 'Hibernate' } elseif ($RbShut.IsChecked) { $fa = 'Shutdown' }
    $Script:Cfg['FinishAction'] = $fa
    $Script:Cfg['IdleMinutes'] = [int]$SldIdleMin.Value; $Script:Cfg['IdleKBps'] = [int]$SldIdleKb.Value
    $Script:Cfg['DisplayOff'] = [int]$SldDisp.Value; $Script:Cfg['CpuMax'] = [int]$SldCpu.Value; $Script:Cfg['Epp'] = [int]$SldEpp.Value
    $Script:Cfg['LimitOthers'] = [bool]$SwLimit.IsChecked; $Script:Cfg['DisableBoost'] = [bool]$SwBoost.IsChecked; $Script:Cfg['LidNothing'] = [bool]$SwLid.IsChecked
    $Script:Cfg['DarkScreen'] = [bool]$SwDark.IsChecked
    $Script:Cfg['Unprotected'] = @($Script:Known.Keys | Where-Object { -not $Script:KnownChecks[$_].IsChecked })
    $Script:Cfg['ExtraProtect'] = $TbExtra.Text
    $PnlIdle.IsEnabled = ($fa -ne 'None'); Set-Dim $PnlIdle $(if ($fa -eq 'None') { 0.45 } else { 1 })
}

function Add-Chip([string]$text) {
    $b = New-Object Windows.Controls.Border
    $b.CornerRadius = 8; $b.Padding = '10,5'; $b.Margin = '0,0,8,8'
    $b.SetResourceReference([Windows.Controls.Border]::BackgroundProperty, 'Surface2')
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = $text
    $b.Child = $t
    [void]$WpSummary.Children.Add($b)
}
function Refresh-Summary {
    $WpSummary.Children.Clear()
    $fa = @{ None = 'Bitince: hiçbir şey'; Sleep = 'Bitince: uyku'; Hibernate = 'Bitince: hazırda beklet'; Shutdown = 'Bitince: bilgisayarı kapat' }
    Add-Chip $(if ($Script:Cfg['DarkScreen']) { 'Ekran ' + $Script:Cfg['DisplayOff'] + ' dk' } else { 'Ekran açık kalır' })
    Add-Chip ('İşlemci %' + $Script:Cfg['CpuMax'])
    Add-Chip ('Enerji tercihi ' + $Script:Cfg['Epp'])
    Add-Chip $(if ($Script:Cfg['DisableBoost']) { 'Turbo kapalı' } else { 'Turbo açık' })
    Add-Chip $(if ($Script:Cfg['LimitOthers']) { 'Diğer uygulamalar sınırlı' } else { 'Sınırlama yok' })
    Add-Chip $fa[[string]$Script:Cfg['FinishAction']]
    if ($Script:Cfg['FinishAction'] -ne 'None') { Add-Chip ('Ağ ' + $Script:Cfg['IdleMinutes'] + ' dk < ' + $Script:Cfg['IdleKBps'] + ' KB/sn') }
}

# Telefondan değiştirilen ayarları al; yoksa pencere eski değerlerle üzerine yazar
$Script:SettingsStamp = [DateTime]::MinValue
function Sync-Settings {
    try {
        $t = (Get-Item -LiteralPath $Script:SettingsFile -ErrorAction Stop).LastWriteTimeUtc
        if ($t -eq $Script:SettingsStamp) { return }
        $j = Get-Content -Raw -LiteralPath $Script:SettingsFile -Encoding UTF8 | ConvertFrom-Json
        foreach ($k in 'FinishAction', 'DisplayOff', 'CpuMax', 'Epp', 'DisableBoost', 'LimitOthers') { if ($null -ne $j.$k) { $Script:Cfg[$k] = $j.$k } }
        $Script:SettingsStamp = $t
        Write-Controls; Refresh-Summary
    }
    catch { }
}

$onChange = { if (-not $Script:Loading) { Read-Controls; Save-Settings; Refresh-Summary } }
foreach ($r in $RbNone, $RbSleep, $RbHib, $RbShut) { $r.Add_Checked($onChange) }
foreach ($s in $SldIdleMin, $SldIdleKb, $SldDisp, $SldCpu, $SldEpp) { $s.Add_ValueChanged($onChange) }
foreach ($s in $SwLimit, $SwBoost, $SwLid, $SwDark) { $s.Add_Click($onChange) }
$TbExtra.Add_TextChanged($onChange)

function Set-Preset($d, $c, $e, $boostOff) {
    $Script:Loading = $true
    $SldDisp.Value = $d; $SldCpu.Value = $c; $SldEpp.Value = $e; $SwBoost.IsChecked = $boostOff
    $Script:Loading = $false
    Read-Controls; Save-Settings; Refresh-Summary
}
$PrBalanced.Add_Click({ Set-Preset 1 70 75 $true })
$PrSaver.Add_Click({ $SwLimit.IsChecked = $true; Set-Preset 1 30 100 $true })
$PrFast.Add_Click({ Set-Preset 1 100 50 $false })

$BtnAll.Add_Click({ foreach ($c in $Script:KnownChecks.Values) { $c.IsChecked = $true }; Read-Controls; Save-Settings })
$BtnNone.Add_Click({ foreach ($c in $Script:KnownChecks.Values) { $c.IsChecked = $false }; Read-Controls; Save-Settings })

$BtnScan.Add_Click({
        $WpRunning.Children.Clear(); $Script:RunningChecks = @()
        $knownNames = @{}
        foreach ($v in $Script:Known.Values) { foreach ($n in $v) { $knownNames[$n.ToLowerInvariant()] = $true } }
        $skip = @('explorer', 'applicationframehost', 'textinputhost', 'systemsettings', 'sleepify', 'powershell', 'pwsh', 'cmd', 'conhost', 'windowsterminal', 'taskmgr', 'searchhost', 'startmenuexperiencehost', 'shellexperiencehost', 'lockapp')
        $seen = @{}
        $cur = @(([string]$TbExtra.Text) -split '[,;]' | ForEach-Object { $_.Trim().ToLowerInvariant() -replace '\.exe$', '' } | Where-Object { $_ })
        foreach ($p in (Get-Process | Where-Object { $_.MainWindowHandle -ne 0 -and $_.MainWindowTitle })) {
            $nm = $p.ProcessName.ToLowerInvariant()
            if ($seen.ContainsKey($nm) -or $knownNames.ContainsKey($nm) -or $skip -contains $nm) { continue }
            $seen[$nm] = $true
            $cb = New-Object Windows.Controls.CheckBox
            $t = $p.MainWindowTitle; if ($t.Length -gt 28) { $t = $t.Substring(0, 28) + '…' }
            $cb.Content = "$($p.ProcessName)  -  $t"
            $cb.Tag = $nm; $cb.Style = $Win.Resources['Check']; $cb.Width = 380; $cb.Margin = '0,0,0,10'
            $cb.IsChecked = ($cur -contains $nm)
            $cb.Add_Click({
                    $list = New-Object System.Collections.Generic.List[string]
                    foreach ($x in @(([string]$TbExtra.Text) -split '[,;]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) { if (-not $list.Contains($x)) { $list.Add($x) } }
                    $tag = [string]$this.Tag
                    if ($this.IsChecked) { if (-not $list.Contains($tag)) { $list.Add($tag) } } else { [void]$list.Remove($tag) }
                    $TbExtra.Text = ($list -join ',')
                })
            [void]$WpRunning.Children.Add($cb)
        }
        if ($WpRunning.Children.Count -eq 0) {
            $t = New-Object Windows.Controls.TextBlock; $t.Text = 'Listede olmayan açık pencereli uygulama bulunamadı.'
            $t.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty, 'SubText')
            [void]$WpRunning.Children.Add($t)
        }
    })

# ------------------------------------------------------------------------------
#  MOTOR KONTROLÜ
# ------------------------------------------------------------------------------
$Script:StartedAt = $null    # Başlat'a basıldığı an
$Script:StartProc = $null
$Script:StopProc = $null
$Script:Mode = 'Off'         # Off | Starting | On | Stopping
$Script:LastLog = ''

function Get-EngineState {
    if (-not (Test-Path -LiteralPath $Script:StateFile)) { return $null }
    try {
        $st = Get-Content -Raw -LiteralPath $Script:StateFile -Encoding UTF8 | ConvertFrom-Json
        $p = Get-Process -Id ([int]$st.MainPid) -ErrorAction SilentlyContinue
        if ($p -and $p.StartTime.Ticks -eq [int64]$st.MainStart) { return $st }
    }
    catch { }
    return $null
}

function Read-LogTail {
    try {
        if (-not (Test-Path -LiteralPath $Script:LogFile)) { return '' }
        $fs = New-Object IO.FileStream($Script:LogFile, 'Open', 'Read', 'ReadWrite')
        try {
            $len = [Math]::Min(6000, $fs.Length); [void]$fs.Seek(-$len, 'End')
            $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)
            $txt = $sr.ReadToEnd()
        }
        finally { $fs.Dispose() }
        $lines = @($txt -split "`r?`n" | Where-Object { $_ })
        if ($lines.Count -gt 40) { $lines = $lines[-40..-1] }
        return ($lines -join "`n")
    }
    catch { return $null }
}

function Set-StatusVisual {
    $good = $Win.Resources['Good']; $bad = $Win.Resources['Bad']; $warn = $Win.Resources['Warn']; $sub = $Win.Resources['SubText']
    switch ($Script:Mode) {
        'On' { $Dot.Fill = $good; $TxtState.Text = 'Aktif'; $ToggleText.Text = 'Durdur ve geri yükle'; $ToggleIcon.Text = [string][char]0xE71A; $BtnToggle.Style = $Win.Resources['BtnDanger'] }
        'Starting' { $Dot.Fill = $warn; $TxtState.Text = 'Başlatılıyor...'; $ToggleText.Text = 'Bekle'; $ToggleIcon.Text = [string][char]0xE916; $BtnToggle.Style = $Win.Resources['BtnPrimary'] }
        'Stopping' { $Dot.Fill = $warn; $TxtState.Text = 'Geri yükleniyor...'; $ToggleText.Text = 'Bekle'; $ToggleIcon.Text = [string][char]0xE916; $BtnToggle.Style = $Win.Resources['BtnPrimary'] }
        default { $Dot.Fill = $sub; $TxtState.Text = 'Kapalı'; $ToggleText.Text = 'Başlat'; $ToggleIcon.Text = [string][char]0xE768; $BtnToggle.Style = $Win.Resources['BtnPrimary'] }
    }
    $BtnToggle.IsEnabled = ($Script:Mode -in 'Off', 'On')
    $locked = ($Script:Mode -ne 'Off')
    $SettingsRoot.IsEnabled = -not $locked; $AppsRoot.IsEnabled = -not $locked
    $SettingsRoot.Opacity = $(if ($locked) { 0.55 } else { 1 }); $AppsRoot.Opacity = $(if ($locked) { 0.55 } else { 1 })
    $TxtLock.Visibility = $(if ($locked) { 'Visible' } else { 'Collapsed' })
}

function Start-Sleepify {
    Read-Controls; Save-Settings
    $c = $Script:Cfg
    $a = '-NoLogo -NoProfile -ExecutionPolicy Bypass -File "{0}" -Auto -FinishAction {1} -DisplayOffMinutes {2} -CpuMaxPercent {3} -EppPercent {4} -IdleMinutes {5} -IdleKBps {6}' -f $Script:Engine, $c['FinishAction'], $c['DisplayOff'], $c['CpuMax'], $c['Epp'], $c['IdleMinutes'], $c['IdleKBps']
    if (-not $c['DarkScreen'] -or $c['TrackMethod'] -eq 'Ocr') { $a += ' -KeepScreenOn' }
    if (-not $c['LimitOthers']) { $a += ' -NoLimit' }
    if (-not $c['DisableBoost']) { $a += ' -KeepBoost' }
    if (-not $c['LidNothing']) { $a += ' -KeepLidAction' }
    $un = @(); foreach ($l in @($c['Unprotected'])) { if ($Script:Known.Contains($l)) { $un += $Script:Known[$l] } }
    if ($un.Count -gt 0) { $a += (' -Unprotect "{0}"' -f ($un -join ',')) }
    $ex = ([string]$c['ExtraProtect']).Trim()
    if ($ex) { $a += (' -ExtraProtect "{0}"' -f ($ex -replace '"', '')) }
    try {
        $Script:StartProc = Start-Process -FilePath 'powershell.exe' -ArgumentList $a -WindowStyle Hidden -PassThru
        $Script:StartedAt = Get-Date
        $Script:Mode = 'Starting'
        $TxtDetail.Text = 'Güç planı hazırlanıyor, ayarlar uygulanıyor...'
        Set-StatusVisual
    }
    catch { Show-Error ('Başlatılamadı: ' + $_.Exception.Message) }
}

function Stop-Sleepify {
    try {
        $Script:StopProc = Start-Process -FilePath 'powershell.exe' -PassThru -WindowStyle Hidden `
            -ArgumentList ('-NoLogo -NoProfile -ExecutionPolicy Bypass -File "{0}" -Restore -Quiet' -f $Script:Engine)
        $Script:Mode = 'Stopping'
        $TxtDetail.Text = 'Orijinal güç planı geri yükleniyor...'
        Set-StatusVisual
    }
    catch { Show-Error ('Geri yükleme başlatılamadı: ' + $_.Exception.Message) }
}

$BtnToggle.Add_Click({
        if ($Script:Mode -eq 'Off') {
            if ($Script:Cfg['TrackMethod'] -eq 'Ocr' -and -not (Get-OcrConfig)) { Show-Msg 'OCR takibi seçili ama pencere ve alan seçilmemiş. Önce Telefon erişimi sayfasından seç.' 'Warning'; return }
            $msg = 'Sleepify başlatılıyor: ekran kısa süre içinde kapanacak ve otomatik uyku engellenecek.'
            if (-not $Script:Cfg['DarkScreen']) { $msg = 'Sleepify başlatılıyor: ekran açık kalacak, otomatik uyku engellenecek.' }
            if ($Script:Cfg['FinishAction'] -eq 'Shutdown') { $msg += "`n`nİndirmeler bitince bilgisayar KAPANACAK (60 sn uyarı verir)." }
            $msg += "`n`nDevam edilsin mi?"
            if ([System.Windows.MessageBox]::Show($msg, 'Sleepify', 'YesNo', 'Question') -eq 'Yes') { Start-Sleepify }
        }
        elseif ($Script:Mode -eq 'On') { Stop-Sleepify }
    })
$BtnRestore.Add_Click({
        if ($Script:Mode -in 'Stopping') { return }
        if ([System.Windows.MessageBox]::Show("Sleepify'ın değiştirdiği her şey geri yüklensin mi?", 'Sleepify', 'YesNo', 'Question') -eq 'Yes') { Stop-Sleepify }
    })

# ------------------------------------------------------------------------------
#  TELEFON SAYFASI
# ------------------------------------------------------------------------------
$Script:PhoneStartAt = $null
function Show-Msg([string]$m, [string]$icon = 'Information') { [void][System.Windows.MessageBox]::Show($m, 'Sleepify', 'OK', $icon) }
function Set-PhoneNote([string]$t) { if ($t) { $TxtPhoneMsg.Text = $t; $TxtPhoneMsg.Visibility = 'Visible' } else { $TxtPhoneMsg.Visibility = 'Collapsed' } }

function Get-ServerPid {
    $f = Join-Path (Get-SleepifyData) 'server.pid'
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    try {
        $parts = ((Get-Content -LiteralPath $f -Raw).Trim()) -split ';'
        $p = Get-Process -Id ([int]$parts[0]) -ErrorAction SilentlyContinue
        if ($p -and [Math]::Abs($p.StartTime.Ticks - [int64]$parts[1]) -lt 20000000) { return [int]$parts[0] }
    }
    catch { }
    return $null
}
function Set-PhoneFirewall([bool]$on, [int]$port) {
    foreach ($n in 'SleepifyPhoneLAN', 'SleepifyPhoneTailscale') { & netsh.exe advfirewall firewall delete rule "name=$n" 2>&1 | Out-Null }
    if ($on) {
        & netsh.exe advfirewall firewall add rule name=SleepifyPhoneLAN dir=in action=allow protocol=TCP localport=$port profile=private remoteip=LocalSubnet 2>&1 | Out-Null
        & netsh.exe advfirewall firewall add rule name=SleepifyPhoneTailscale dir=in action=allow protocol=TCP localport=$port profile=any remoteip=100.64.0.0/10 2>&1 | Out-Null
    }
}
function Start-PhoneServer {
    [void](Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $Script:ServerPath))
    $Script:PhoneStartAt = Get-Date
}
function Stop-PhoneServer {
    $sp = Get-ServerPid
    if ($sp) { try { Stop-Process -Id $sp -Force -ErrorAction Stop } catch { } }
    $Script:PhoneStartAt = $null
}
function Restart-PhoneServer {
    $sp = Get-ServerPid
    $old = $null; if ($sp) { $old = Get-Process -Id $sp -ErrorAction SilentlyContinue }
    Stop-PhoneServer
    if ($old) { [void]$old.WaitForExit(5000) }
    Start-PhoneServer
}
function Get-LocalAddresses([int]$port) {
    $lines = @()
    foreach ($n in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ($n.OperationalStatus -ne 'Up' -or $n.NetworkInterfaceType -eq 'Loopback') { continue }
        foreach ($ua in $n.GetIPProperties().UnicastAddresses) {
            if ($ua.Address.AddressFamily -ne 'InterNetwork') { continue }
            $ip = $ua.Address.ToString()
            if ($ip.StartsWith('169.254.')) { continue }
            $tag = $n.Name
            $o = $ip.Split('.'); if ([int]$o[0] -eq 100 -and [int]$o[1] -ge 64 -and [int]$o[1] -le 127) { $tag = 'Tailscale/VPN' }
            $lines += ('http://{0}:{1}    ({2})' -f $ip, $port, $tag)
        }
    }
    return $lines
}
function Update-PhoneUi {
    $c = Get-PhoneConfig
    $srv = Get-ServerPid
    $starting = ($Script:PhoneStartAt -and ((Get-Date) - $Script:PhoneStartAt).TotalSeconds -lt 10)
    if ($srv) { $SwPhone.IsChecked = $true; $TxtPhoneState.Text = ('Çalışıyor  ·  port {0}' -f $c['Port']); $Script:PhoneStartAt = $null }
    elseif ($starting) { $SwPhone.IsChecked = $true; $TxtPhoneState.Text = 'Başlatılıyor...' }
    else {
        if ($Script:PhoneStartAt) {
            $Script:PhoneStartAt = $null
            Set-PhoneNote ("Sunucu başlatılamadı. Port başka bir program tarafından kullanılıyor olabilir. Ayrıntı: $((Join-Path (Get-SleepifyData) 'server.log'))")
        }
        $SwPhone.IsChecked = $false; $TxtPhoneState.Text = 'Kapalı'
    }
    if ($c['PinHash']) { $TxtPinInfo.Text = 'PIN ayarlı. Değiştirmek için yenisini yazıp kaydet.' } else { $TxtPinInfo.Text = 'PIN henüz ayarlanmadı. Telefon erişimini açmadan önce bir PIN belirle.' }
    $addr = @(Get-LocalAddresses ([int]$c['Port']))
    if ($addr.Count -gt 0) { $TxtAddrs.Text = ($addr -join "`r`n") } else { $TxtAddrs.Text = 'Ağ bağlantısı bulunamadı.' }
    try {
        $lf = Join-Path (Get-SleepifyData) 'phone_actions.log'
        if (Test-Path -LiteralPath $lf) {
            $t = (@(Get-Content -LiteralPath $lf -Tail 25 -Encoding UTF8) -join "`r`n")
            if ($t -ne $TxtPhoneLog.Text) { $TxtPhoneLog.Text = $t; $TxtPhoneLog.ScrollToEnd() }
        }
    }
    catch { }
}
function Write-PhoneControls {
    $c = Get-PhoneConfig
    $TbPort.Text = [string]$c['Port']; $TbQbUrl.Text = [string]$c['QbUrl']; $TbQbUser.Text = [string]$c['QbUser']
    $CkAutoStart.IsChecked = [bool]$c['AutoStart']
}

$SwPhone.Add_Click({
        $c = Get-PhoneConfig
        if ($SwPhone.IsChecked) {
            if (-not $c['PinHash']) { $SwPhone.IsChecked = $false; Show-Msg 'Önce bir PIN belirleyip "PIN''i kaydet"e bas.' 'Warning'; return }
            $port = 0; if (-not [int]::TryParse($TbPort.Text, [ref]$port) -or $port -lt 1024 -or $port -gt 65535) { $SwPhone.IsChecked = $false; Show-Msg 'Port 1024 ile 65535 arasında olmalı.' 'Warning'; return }
            $c['Port'] = $port; $c['Enabled'] = $true; Save-PhoneConfig $c
            Set-PhoneNote ''
            try { Set-PhoneFirewall $true $port } catch { Set-PhoneNote 'Güvenlik duvarı kuralı eklenemedi; telefon bağlanamayabilir.' }
            if (-not (Get-ServerPid)) { Start-PhoneServer }
            $TxtPhoneState.Text = 'Başlatılıyor...'
            Set-PhoneNote "Telefon ağın 'Özel' (Private) olarak işaretliyse yerel ağdan bağlanabilir. Ağ 'Genel' ise Windows Ayarları > Ağ'dan Özel yap."
        }
        else {
            $c['Enabled'] = $false; Save-PhoneConfig $c
            Stop-PhoneServer
            try { Set-PhoneFirewall $false 0 } catch { }
            Set-PhoneNote ''
        }
        Update-PhoneUi
    })
$BtnRestartSrv.Add_Click({
        if (-not (Get-PhoneConfig)['Enabled']) { Show-Msg 'Önce telefon erişimini aç.' 'Warning'; return }
        try { Set-PhoneFirewall $true ([int](Get-PhoneConfig)['Port']) } catch { }
        Restart-PhoneServer
        Set-PhoneNote 'Site yeniden başlatılıyor. Telefon PIN''i tekrar isteyecek.'
        Update-PhoneUi
    })
$BtnSavePin.Add_Click({
        $pin = $PbPin.Password
        if ($pin.Length -lt 6) { Show-Msg 'PIN en az 6 karakter olmalı.' 'Warning'; return }
        try { Set-PhonePin $pin; $PbPin.Clear(); Show-Msg 'PIN kaydedildi. Telefonda bir sonraki girişte geçerli olur.' }
        catch { Show-Msg ('PIN kaydedilemedi: ' + $_.Exception.Message) 'Error' }
        Update-PhoneUi
    })
$BtnSavePort.Add_Click({
        $port = 0
        if (-not [int]::TryParse($TbPort.Text, [ref]$port) -or $port -lt 1024 -or $port -gt 65535) { Show-Msg 'Port 1024 ile 65535 arasında olmalı.' 'Warning'; return }
        $c = Get-PhoneConfig; $c['Port'] = $port; Save-PhoneConfig $c
        if ($c['Enabled']) {
            try { Set-PhoneFirewall $true $port } catch { }
            Restart-PhoneServer
            Show-Msg 'Port kaydedildi, telefon sunucusu yeni portla yeniden başlatıldı.'
        }
        else { Show-Msg 'Port kaydedildi.' }
        Update-PhoneUi
    })
$BtnSaveQb.Add_Click({
        $c = Get-PhoneConfig
        $c['QbUrl'] = $TbQbUrl.Text.Trim(); $c['QbUser'] = $TbQbUser.Text.Trim()
        if ($PbQb.Password.Length -gt 0) { $c['QbPass'] = Protect-Secret $PbQb.Password; $PbQb.Clear() }
        Save-PhoneConfig $c
        Show-Msg 'qBittorrent bilgileri kaydedildi (sunucu birkaç saniye içinde kullanır).'
    })
$CkAutoStart.Add_Click({
        $c = Get-PhoneConfig; $c['AutoStart'] = [bool]$CkAutoStart.IsChecked; Save-PhoneConfig $c
        try {
            if ($c['AutoStart']) {
                $who = '{0}\{1}' -f $env:USERDOMAIN, $env:USERNAME
                $act = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $Script:ServerPath)
                $trg = New-ScheduledTaskTrigger -AtLogOn -User $who
                $pri = New-ScheduledTaskPrincipal -UserId $who -LogonType Interactive -RunLevel Highest
                $set = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
                [void](Register-ScheduledTask -TaskName 'SleepifyPhoneServer' -Action $act -Trigger $trg -Principal $pri -Settings $set -Force)
                Show-Msg 'Tamam. Windows''a giriş yapınca telefon sunucusu kendiliğinden başlar (telefon erişimi açıksa).'
            }
            else { Unregister-ScheduledTask -TaskName 'SleepifyPhoneServer' -Confirm:$false -ErrorAction SilentlyContinue }
        }
        catch { Show-Msg ('Otomatik başlatma ayarlanamadı: ' + $_.Exception.Message) 'Error' }
    })
$BtnCopyAddr.Add_Click({
        $first = ($TxtAddrs.Text -split "`r?`n")[0] -replace '\s{2,}.*$', ''
        if ($first -like 'http*') { try { [Windows.Clipboard]::SetText($first); Show-Msg ("Kopyalandı:`n$first") } catch { } }
    })
$phoneTimer = New-Object Windows.Threading.DispatcherTimer
$phoneTimer.Interval = [TimeSpan]::FromSeconds(3)
$phoneTimer.Add_Tick({ if ($PgPhone.Visibility -eq 'Visible' -or $Script:PhoneStartAt) { Update-PhoneUi } })

$BtnOpenLog.Add_Click({
        if (-not (Test-Path -LiteralPath $Script:EngineDir)) { New-Item -ItemType Directory -Path $Script:EngineDir -Force | Out-Null }
        Start-Process explorer.exe $Script:EngineDir
    })
$BtnShortcut.Add_Click({
        try {
            $ws = New-Object -ComObject WScript.Shell
            $lnk = $ws.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'Sleepify.lnk'))
            $exe = Join-Path $Script:AppDir 'Sleepify.exe'
            if (Test-Path -LiteralPath $exe) { $lnk.TargetPath = $exe }
            else {
                $lnk.TargetPath = Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'
                $lnk.Arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "{0}"' -f (Join-Path $Script:AppDir 'Sleepify.ps1')
                $lnk.WindowStyle = 7
            }
            $lnk.WorkingDirectory = $Script:AppDir
            if (Test-Path -LiteralPath $Script:IconFile) { $lnk.IconLocation = $Script:IconFile }
            $lnk.Save()
            [void][System.Windows.MessageBox]::Show('Masaüstüne Sleepify kısayolu eklendi.', 'Sleepify', 'OK', 'Information')
        }
        catch { Show-Error ('Kısayol oluşturulamadı: ' + $_.Exception.Message) }
    })

# ------------------------------------------------------------------------------
#  İNDİRME TAKİP YÖNTEMİ VE OCR KURULUMU
# ------------------------------------------------------------------------------
function Update-TrackUi {
    $ocr = ($Script:Cfg['TrackMethod'] -eq 'Ocr')
    $RbOcr.IsChecked = $ocr; $RbClassic.IsChecked = -not $ocr
    $c = Get-OcrConfig
    $BtnOcrArea.Visibility = $(if ($ocr) { 'Visible' } else { 'Collapsed' })
    $TxtOcrInfo.Visibility = $BtnOcrArea.Visibility
    $TxtOcrInfo.Text = $(if ($c) { "Seçili pencere: $($c.Title)" } else { 'Henüz pencere ve alan seçilmedi.' })
    $SwDark.IsEnabled = -not $ocr
    $TxtDarkInfo.Text = $(if ($ocr) { 'OCR takibi seçiliyken kapalı tutulur.' } else { 'Açıksa Sleepify çalışırken ekran kapanır.' })
}

function New-OcrDialog([string]$body, [string]$title) {
    $x = '<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" WindowStartupLocation="CenterOwner" FontFamily="Segoe UI" FontSize="13" SizeToContent="WidthAndHeight" ResizeMode="NoResize">' + $body + '</Window>'
    $d = [Windows.Markup.XamlReader]::Parse($x)
    $d.Resources.MergedDictionaries.Add($Script:Win.Resources)
    $d.SetResourceReference([Windows.Window]::BackgroundProperty, 'Bg')
    $d.SetResourceReference([Windows.Window]::ForegroundProperty, 'Text')
    $d.Title = $title; $d.Owner = $Script:Win
    return $d
}

function Show-OcrWarning {
    $d = New-OcrDialog '<StackPanel Margin="22" Width="380"><TextBlock TextWrapping="Wrap" Text="Dikkat: bu seçenek daha fazla elektrik tüketimine yol açabilir. OCR takibinde ekran açık kalır."/><StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0"><Button Style="{DynamicResource Btn}" x:Name="No" Content="Vazgeç" IsCancel="True" Padding="14,6" Margin="0,0,8,0"/><Button Style="{DynamicResource Btn}" x:Name="Yes" Content="Devam et" Padding="14,6"/></StackPanel></StackPanel>' 'OCR indirme takibi'
    $d.FindName('Yes').Add_Click({ param($b) [Windows.Window]::GetWindow($b).DialogResult = $true })
    return [bool]$d.ShowDialog()
}

function Select-OcrWindow {
    $d = New-OcrDialog '<StackPanel Margin="18" Width="460"><TextBlock Text="İndirme yapan pencereyi seç (simge durumunda olmasın)." Margin="0,0,0,10"/><ListBox x:Name="List" Height="260" Background="{DynamicResource Surface}" Foreground="{DynamicResource Text}"/><StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,12,0,0"><Button Style="{DynamicResource Btn}" x:Name="No" Content="Vazgeç" IsCancel="True" Padding="14,6" Margin="0,0,8,0"/><Button Style="{DynamicResource Btn}" x:Name="Yes" Content="Seç" IsDefault="True" Padding="14,6"/></StackPanel></StackPanel>' 'Pencere seçimi'
    $list = $d.FindName('List')
    $wins = @(Get-OcrWindows | Where-Object { -not $_.Minimized -and $_.Process -ne 'powershell' })
    foreach ($w in $wins) { [void]$list.Items.Add("$($w.Title)  ($($w.Process))") }
    $d.FindName('Yes').Add_Click({ param($b) $dlg = [Windows.Window]::GetWindow($b); if ($dlg.FindName('List').SelectedIndex -ge 0) { $dlg.DialogResult = $true } })
    if (-not $d.ShowDialog()) { return $null }
    return $wins[$list.SelectedIndex]
}

# Pencere görüntüsü üzerinde fareyle dikdörtgen çizilir
function Select-OcrArea($bmp) {
    $maxW = [Math]::Min(1100.0, [Windows.SystemParameters]::WorkArea.Width - 80)
    $maxH = [Math]::Min(700.0, [Windows.SystemParameters]::WorkArea.Height - 170)
    $k = [Math]::Min(1.0, [Math]::Min($maxW / $bmp.Width, $maxH / $bmp.Height))
    $w = [int]($bmp.Width * $k); $h = [int]($bmp.Height * $k)
    $d = New-OcrDialog ('<StackPanel Margin="14"><TextBlock x:Name="Info" Text="Yüzdenin göründüğü küçük alanı fareyle sürükleyerek çiz." Margin="0,0,0,10"/><Canvas x:Name="Cv" Width="' + $w + '" Height="' + $h + '" Cursor="Cross" ClipToBounds="True" Background="Black"><Image x:Name="Img" Width="' + $w + '" Height="' + $h + '" Stretch="Fill"/><Rectangle x:Name="Box" Stroke="#FF3B30" StrokeThickness="2" Fill="#33FF3B30" Visibility="Collapsed"/></Canvas><StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,12,0,0"><Button Style="{DynamicResource Btn}" x:Name="No" Content="Vazgeç" IsCancel="True" Padding="14,6" Margin="0,0,8,0"/><Button Style="{DynamicResource Btn}" x:Name="Again" Content="Yeniden seç" Padding="14,6" Margin="0,0,8,0"/><Button Style="{DynamicResource Btn}" x:Name="Yes" Content="Onayla" Padding="14,6" IsEnabled="False"/></StackPanel></StackPanel>') 'Alan seçimi'
    $ms = New-Object IO.MemoryStream
    $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png); $ms.Position = 0
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit(); $img.CacheOption = 'OnLoad'; $img.StreamSource = $ms; $img.EndInit(); $ms.Dispose()
    $d.FindName('Img').Source = $img
    $Script:Sel = @{ drag = $false; x0 = 0.0; y0 = 0.0; x = 0.0; y = 0.0; w = 0.0; h = 0.0; cv = $d.FindName('Cv'); box = $d.FindName('Box'); yes = $d.FindName('Yes') }
    $Script:Sel.cv.Add_MouseLeftButtonDown({ param($s, $e)
            $p = $e.GetPosition($Script:Sel.cv); $Script:Sel.drag = $true; $Script:Sel.x0 = $p.X; $Script:Sel.y0 = $p.Y
            $Script:Sel.w = 0; $Script:Sel.h = 0; $Script:Sel.yes.IsEnabled = $false; $Script:Sel.box.Visibility = 'Collapsed'
            [void]$Script:Sel.cv.CaptureMouse() })
    $Script:Sel.cv.Add_MouseMove({ param($s, $e)
            if (-not $Script:Sel.drag) { return }
            $p = $e.GetPosition($Script:Sel.cv)
            $px = [Math]::Max(0, [Math]::Min($p.X, $Script:Sel.cv.Width)); $py = [Math]::Max(0, [Math]::Min($p.Y, $Script:Sel.cv.Height))
            $Script:Sel.x = [Math]::Min($px, $Script:Sel.x0); $Script:Sel.y = [Math]::Min($py, $Script:Sel.y0)
            $Script:Sel.w = [Math]::Abs($px - $Script:Sel.x0); $Script:Sel.h = [Math]::Abs($py - $Script:Sel.y0)
            [Windows.Controls.Canvas]::SetLeft($Script:Sel.box, $Script:Sel.x); [Windows.Controls.Canvas]::SetTop($Script:Sel.box, $Script:Sel.y)
            $Script:Sel.box.Width = $Script:Sel.w; $Script:Sel.box.Height = $Script:Sel.h; $Script:Sel.box.Visibility = 'Visible' })
    $Script:Sel.cv.Add_MouseLeftButtonUp({
            $Script:Sel.drag = $false; $Script:Sel.cv.ReleaseMouseCapture()
            $Script:Sel.yes.IsEnabled = ($Script:Sel.w -ge 8 -and $Script:Sel.h -ge 8) })
    $d.FindName('Again').Add_Click({ $Script:Sel.box.Visibility = 'Collapsed'; $Script:Sel.w = 0; $Script:Sel.h = 0; $Script:Sel.yes.IsEnabled = $false })
    $Script:Sel.yes.Add_Click({ param($b) [Windows.Window]::GetWindow($b).DialogResult = $true })
    if (-not $d.ShowDialog()) { return $null }
    return @{ X = $Script:Sel.x / $w; Y = $Script:Sel.y / $h; W = $Script:Sel.w / $w; H = $Script:Sel.h / $h }
}

# $true: kurulum kaydedildi
function Invoke-OcrSetup {
    if (-not (Initialize-SleepifyOcr)) { Show-Msg ('OCR başlatılamadı: ' + $Script:OcrError) 'Error'; return $false }
    $target = Select-OcrWindow
    if (-not $target) { return $false }
    $bmp = $null
    try {
        $bmp = Get-OcrWindowBitmap $target.Handle
        while ($true) {
            $a = Select-OcrArea $bmp
            if (-not $a) { return $false }
            $cfg = [pscustomobject]@{ Process = $target.Process; Title = $target.Title; X = $a.X; Y = $a.Y; W = $a.W; H = $a.H }
            $r = Read-OcrOnce $cfg
            if ($r.ok) { $q = "Seçtiğin alandan okunan: %$($r.value)`n`nDoğruysa Evet, alanı yeniden seçmek için Hayır." }
            else { $q = "$($r.reason)`n`nYine de bu alan kaydedilsin mi? (Hayır: yeniden seç)" }
            if ([System.Windows.MessageBox]::Show($q, 'Sleepify', 'YesNo', 'Question') -eq 'Yes') { Save-OcrConfig $cfg; return $true }
        }
    }
    catch { Show-Msg ('OCR kurulumu yapılamadı: ' + $_.Exception.Message) 'Error'; return $false }
    finally { if ($bmp) { $bmp.Dispose() } }
}

function Set-TrackMethod([string]$m) {
    if ($Script:Cfg['TrackMethod'] -eq $m) { return }
    if ($m -eq 'Ocr') {
        if ($Script:Mode -ne 'Off') { Show-Msg 'OCR takibine geçmek için önce Sleepify''ı durdur.' 'Warning'; Update-TrackUi; return }
        if (-not (Show-OcrWarning) -or -not (Invoke-OcrSetup)) { Update-TrackUi; return }
        $Script:Cfg['DarkBeforeOcr'] = $Script:Cfg['DarkScreen']; $Script:Cfg['DarkScreen'] = $false
    }
    else { $Script:Cfg['DarkScreen'] = $Script:Cfg['DarkBeforeOcr'] }
    $Script:Cfg['TrackMethod'] = $m
    Write-Controls; Update-TrackUi; Save-Settings; Refresh-Summary
}
$RbOcr.Add_Click({ Set-TrackMethod 'Ocr' })
$RbClassic.Add_Click({ Set-TrackMethod 'Classic' })
$BtnOcrArea.Add_Click({ if (Invoke-OcrSetup) { Update-TrackUi } })

# ------------------------------------------------------------------------------
#  DURUM DÖNGÜSÜ (1 sn)
# ------------------------------------------------------------------------------
$Script:Tick = 0
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(1)
$timer.Add_Tick({
        $Script:Tick++
        if (($Script:Tick % 2) -eq 0) { Sync-Settings }
        $st = $null
        if (($Script:Tick % 2) -eq 0 -or $Script:Mode -ne 'On') { $st = Get-EngineState }

        switch ($Script:Mode) {
            'Off' {
                if ($st) { $Script:Mode = 'On'; $Script:StartedAt = $null; Set-StatusVisual }   # dışarıdan başlatılmış / pencere yeniden açılmış
            }
            'Starting' {
                if ($st -and @($st.Changes).Count -gt 0) { $Script:Mode = 'On'; Set-StatusVisual }
                elseif ($Script:StartProc -and $Script:StartProc.HasExited -and -not $st) {
                    $Script:Mode = 'Off'; Set-StatusVisual
                    $TxtDetail.Text = 'Başlatılamadı. Aşağıdaki kayda ve Bilgilendirme > Kayıt klasörünü aç bölümüne bak.'
                }
                elseif (((Get-Date) - $Script:StartedAt).TotalSeconds -gt 90 -and -not $st) {
                    $Script:Mode = 'Off'; Set-StatusVisual; $TxtDetail.Text = 'Başlatma zaman aşımına uğradı.'
                }
            }
            'On' {
                if (($Script:Tick % 2) -eq 0 -and -not $st) { $Script:Mode = 'Off'; Set-StatusVisual; $TxtDetail.Text = 'Sleepify durdu ve ayarlar geri yüklendi.'; $TxtSpeed.Visibility = 'Collapsed' }
            }
            'Stopping' {
                if ($Script:StopProc -and $Script:StopProc.HasExited) {
                    $Script:Mode = 'Off'; Set-StatusVisual; $TxtDetail.Text = 'Ayarlar geri yüklendi. Bilgisayar normal güç davranışında.'; $TxtSpeed.Visibility = 'Collapsed'
                }
            }
        }

        if ($Script:Mode -eq 'On') {
            $start = $null
            if ($st) { try { $s = $st.Started; if ($s -is [datetime]) { $start = $s } else { $start = [datetime]::Parse([string]$s, [Globalization.CultureInfo]::InvariantCulture, 'RoundtripKind') } } catch { } }
            if ($start) { $el = (Get-Date) - $start; $TxtDetail.Text = ('Düşük güç modu çalışıyor  ·  süre: {0:00}:{1:00}:{2:00}' -f [int][Math]::Floor($el.TotalHours), $el.Minutes, $el.Seconds) }
            elseif (-not $TxtDetail.Text.StartsWith('Düşük')) { $TxtDetail.Text = 'Düşük güç modu çalışıyor.' }
        }

        if (($Script:Tick % 3) -eq 0) {
            $log = Read-LogTail
            if ($null -ne $log -and $log -ne $Script:LastLog) {
                $Script:LastLog = $log; $TxtLog.Text = $log; $TxtLog.ScrollToEnd()
                $m = [regex]::Matches($log, 'ağ hızı ~([\d\.,]+) KB/sn')
                if ($m.Count -gt 0 -and $Script:Mode -eq 'On') { $TxtSpeed.Text = 'Son ölçülen ağ hızı: ' + $m[$m.Count - 1].Groups[1].Value + ' KB/sn'; $TxtSpeed.Visibility = 'Visible' }
            }
        }
    })

$Win.Add_Closing({
        Sync-Settings
        Read-Controls; Save-Settings
        # Telefon erişimi açıksa pencere kapanırken sunucunun arka planda çalıştığından emin ol
        try { $c = Get-PhoneConfig; if ($c['Enabled'] -and $c['PinHash'] -and -not (Get-ServerPid)) { Start-PhoneServer } } catch { }
        try { $Script:Mutex.ReleaseMutex() } catch { }
    })

Write-Controls
Write-PhoneControls
Update-TrackUi
Refresh-Summary
Set-StatusVisual
$timer.Start()
$phoneTimer.Start()
[void]$Win.ShowDialog()
