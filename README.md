## ⚡ How It Works & Quick Start Guide

This tool applies **live, memory-only (RAM) optimizations** directly to your Android kernel, CPU/GPU cgroups, storage I/O queues, and network buffers over ADB. 

* 🛡️ **100% Systemless & Safe:** Zero files are written to `/system`, `/vendor`, or boot scripts.
* 🔄 **Temporary by Design:** All changes live strictly in RAM and **reset automatically when you reboot** your phone.
* 📊 **Full Terminal Report:** Automatically verifies every tweak (`[ OK ]`, `[FIX ]`, `[SKIP]`, `[WARN]`) and saves a timestamped log to your Desktop.

---

## 📋 Prerequisites

1. **Rooted Android Device:** Your phone must be rooted via **Magisk**, **KernelSU**, **APatch**, or any of their active forks (e.g., *KernelSU Next*, *Magisk Alpha/Kitsune*, *SukiSU*).
2. **USB Debugging Enabled:** 
   * Go to **Settings → About phone** and tap **Build number** 7 times to unlock Developer Options.
   * Go to **Settings → System → Developer options** and enable **USB debugging**.
3. **PC Connection:** Connect your phone to your Windows PC via USB cable (or Wireless ADB) and tap **Allow** on the *"Allow USB debugging?"* prompt on your phone screen.
4. ** download the above tweaks.ps1 file into ur computer.
---

## 🔐 Step 1: Grant Root (`su`) Access to ADB Shell

Before running the script, make sure your root manager allows the **Shell (`com.android.shell`)** to run root commands:

### 🟢 Method A: Using Magisk (or Magisk Forks)
1. Run the `.bat` or `.ps1` script on your PC while your phone screen is unlocked.
2. Watch your phone screen — a **Superuser Request** popup will appear asking permission for **Shell**.
3. Tap **Grant** (if you miss the 10-second prompt, open the **Magisk app → Superuser** tab and toggle **Shell** ON, then re-run the script).

### 🔵 Method B: Using KernelSU / APatch (or Their Forks like KernelSU Next)
*Note: KernelSU and APatch do **not** show a popup prompt for ADB Shell by default — you must grant it manually inside the app:*
1. Open your **KernelSU / KernelSU Next / APatch** manager app on your phone.
2. Tap the **Superuser** (shield/root) tab at the bottom.
3. Tap the **Search** icon at the top, type **`shell`** (or look for **`com.android.shell` / `Shell` / UID `2000`**).
   * *(Tip: If `Shell` is hidden, tap the three-dot menu `⋮` in the top corner and enable **Show system apps**).*
4. Select **Shell** and toggle **Superuser / Root Access** to **ON**.

---

## 🚀 Step 2: Run the Optimizer on Your PC

Make sure your phone is connected and detected by your PC, then choose **either** method below:

### 💻 Option 1: Using the Batch File (`.bat`) — Easiest (One-Click)
1. Download or locate **`optimize_phone.bat`** on your PC.
2. **Double-click** **`optimize_phone.bat`** to launch it.
3. Sit back — the script will automatically detect ADB, connect to your phone, verify root, apply all optimizations, and display the final summary right in the terminal window.

### 💙 Option 2: Using the PowerShell Script (`.ps1`)
1. Download or locate **`optimize_phone.ps1`** on your PC.
2. Right-click **`optimize_phone.ps1`** and select **Run with PowerShell** — *or* open a PowerShell terminal in the folder and run:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\optimize_phone.ps1
   ```
3. Watch the color-coded live verification run in your terminal and check the final summary at the bottom.

---

## 🎉 Done!
Enjoy your **faster network response, lower ping jitter, reduced CPU/I/O overhead, and smoother UI!**  
*(Remember: Whenever you reboot your phone, just double-click the script again to re-apply everything in seconds.)*
