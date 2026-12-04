// mb_DesktopMode: adds "View > Desktop Mode" to MusicBee (also bindable under
// Preferences > Hotkeys as "Desktop Mode: On/Off").
//
// It turns the Omarchy desktop widgets (spinning record + reactive rays, the
// mikhail.musicbee-desktop shell plugin) on and off by writing the same state
// file the shell watches: ~/.local/state/mikhail.musicbee-desktop/enabled
// ("1" on, "0" off). MusicBee runs under Wine, so the Linux home is reached
// through Wine's Z: drive (WINEHOMEDIR).
using System;
using System.IO;
using System.Windows.Forms;

namespace MusicBeePlugin
{
    public partial class Plugin
    {
        private MusicBeeApiInterface mbApi;
        private readonly PluginInfo about = new PluginInfo();
        private ToolStripMenuItem menuItem;

        public PluginInfo Initialise(IntPtr apiInterfacePtr)
        {
            mbApi = new MusicBeeApiInterface();
            mbApi.Initialise(apiInterfacePtr);

            about.PluginInfoVersion = PluginInfoVersion;
            about.Name = "Desktop Mode";
            about.Description = "Turns the Omarchy desktop widgets (spinning record and music rays) on and off";
            about.Author = "mikhail";
            about.TargetApplication = "";
            about.Type = PluginType.General;
            about.VersionMajor = 1;
            about.VersionMinor = 0;
            about.Revision = 0;
            about.MinInterfaceVersion = MinInterfaceVersion;
            about.MinApiRevision = MinApiRevision;
            about.ReceiveNotifications = ReceiveNotificationFlags.StartupOnly;
            about.ConfigurationPanelHeight = 0;

            menuItem = mbApi.MB_AddMenuItem("mnuView/Desktop Mode", "Desktop Mode: On/Off", OnToggle) as ToolStripMenuItem;
            if (menuItem != null)
            {
                menuItem.Checked = IsOn();
                // The mode can also be switched from the desktop (Super+Alt+M):
                // refresh the check mark whenever the View menu opens.
                ToolStripMenuItem parent = menuItem.OwnerItem as ToolStripMenuItem;
                if (parent != null)
                    parent.DropDownOpening += delegate { menuItem.Checked = IsOn(); };
            }
            return about;
        }

        private static string StateFile()
        {
            string home = Environment.GetEnvironmentVariable("WINEHOMEDIR");
            if (string.IsNullOrEmpty(home))
                return null;
            if (home.StartsWith(@"\??\"))
                home = home.Substring(4);
            return Path.Combine(home, @".local\state\mikhail.musicbee-desktop\enabled");
        }

        private static bool IsOn()
        {
            try
            {
                string path = StateFile();
                return path != null && File.Exists(path) && File.ReadAllText(path).Trim() == "1";
            }
            catch (Exception)
            {
                return false;
            }
        }

        private void OnToggle(object sender, EventArgs e)
        {
            string path = StateFile();
            if (path == null)
                return;
            bool on = !IsOn();
            try
            {
                Directory.CreateDirectory(Path.GetDirectoryName(path));
                File.WriteAllText(path, on ? "1\n" : "0\n");
                if (menuItem != null)
                    menuItem.Checked = on;
            }
            catch (Exception ex)
            {
                MessageBox.Show("Desktop Mode: could not write " + path + "\n" + ex.Message, "Desktop Mode");
            }
        }

        public bool Configure(IntPtr panelHandle)
        {
            return false;
        }

        public void SaveSettings()
        {
        }

        public void Close(PluginCloseReason reason)
        {
        }

        public void Uninstall()
        {
        }

        public void ReceiveNotification(string sourceFileUrl, NotificationType type)
        {
        }
    }
}
