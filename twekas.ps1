<#
.SYNOPSIS
    Self-Contained Android Kernel, Network, Storage, VM, WALT, GPU & Cgroup Optimizer
.DESCRIPTION
    Combines all sysctl, sysfs, network UDP/TCP/Fragmentation/Neighbor thresholds, storage I/O,
    VM writeback/reserves, WALT governor, Adreno kgsl-3d0 GPU, and cgroup tweaks.
    Features automatic ADB recovery, root verification, self-healing sysfs/sysctl retries,
    comprehensive timestamped logging, a final statistics dashboard, and prevents window closure.
#>

$ErrorActionPreference = "Continue"
$Timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$LogDir = "$HOME\Desktop\Android_Opt_Logs"
$LogFile = "$LogDir\opt_log_$Timestamp.txt"

if (-not (Test-Path $LogDir)) {
    New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
}

function Write-Log {
    param(
        [string]$Message,
        [string]$Level = "INFO",
        [ConsoleColor]$Color = "White"
    )
    $time = Get-Date -Format "HH:mm:ss"
    $formatted = "[$time] [$Level] $Message"
    Write-Host $formatted -ForegroundColor $Color
    Add-Content -Path $LogFile -Value $formatted -Encoding UTF8
}

# Trackers for the final Windows-side dashboard
$Stats = @{
    OK          = 0
    FIXED       = 0
    SKIP        = 0
    WARN        = 0
    ERR         = 0
    UXThreads   = "0"
    DeviceModel = "Unknown"
    AndroidVer  = "Unknown"
    KernelVer   = "Unknown"
    StartTime   = Get-Date
}

try {
    Write-Log "=== Starting Self-Contained Android System Optimization ===" "START" "Cyan"
    Write-Log "Full execution log will be saved to: $LogFile" "INFO" "Gray"

    # 1. Verify ADB Installation & Auto-Locate if missing from PATH
    if (-not (Get-Command adb -ErrorAction SilentlyContinue)) {
        Write-Log "'adb' not found in system PATH. Searching common SDK/Platform-Tools locations..." "WARN" "Yellow"
        $commonPaths = @(
            "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe",
            "C:\platform-tools\adb.exe",
            "C:\adb\adb.exe",
            "$HOME\scoop\shims\adb.exe"
        )
        $foundAdb = $commonPaths | Where-Object { Test-Path $_ } | Select-Object -First 1
        if ($foundAdb) {
            $env:PATH += ";$(Split-Path $foundAdb -Parent)"
            Write-Log "Auto-resolved ADB at: $foundAdb" "FIX" "Green"
        } else {
            throw "CRITICAL: 'adb.exe' could not be found on this PC. Install Android Platform-Tools and retry."
        }
    }

    # 2. Check Device Connection & Auto-Heal ADB Daemon
    Write-Log "Checking ADB connection state..." "INFO" "White"
    $devices = adb devices | Select-String -Pattern "\tdevice$"
    if (-not $devices) {
        Write-Log "No active device detected. Restarting ADB server to recover connection..." "WARN" "Yellow"
        adb kill-server 2>$null
        Start-Sleep -Seconds 1
        adb start-server 2>$null
        Write-Log "Waiting for device (ensure USB Debugging is enabled and authorized on phone)..." "INFO" "Cyan"
        adb wait-for-device
    }

    $Stats.DeviceModel = (adb shell getprop ro.product.model 2>$null).Trim()
    $Stats.AndroidVer  = (adb shell getprop ro.build.version.release 2>$null).Trim()
    $Stats.KernelVer   = (adb shell uname -r 2>$null).Trim()
    Write-Log "Connected to: $($Stats.DeviceModel) (Android $($Stats.AndroidVer) | Kernel $($Stats.KernelVer))" "OK" "Green"

    # 3. Verify & Self-Heal Root Access
    Write-Log "Verifying Root (Magisk / KernelSU / APatch) privileges..." "INFO" "White"
    $uidCheck = (adb shell "su -c 'id'" 2>$null)
    if ($uidCheck -notmatch "uid=0") {
        Write-Log "Standard 'su' failed. Attempting fallback su binary paths..." "WARN" "Yellow"
        $uidCheck = (adb shell "/system/bin/su -c 'id' || /sbin/su -c 'id' || /debug_ramdisk/su -c 'id'" 2>$null)
        if ($uidCheck -notmatch "uid=0") {
            throw "CRITICAL: Root access denied or unavailable. Grant shell root permission on your phone."
        }
    }
    Write-Log "Root access confirmed (uid=0)." "OK" "Green"

    # 4. Combined Android Shell Optimization & Self-Healing Payload
    $androidScript = @'
PASS=0
FIXED=0
FAIL=0
SKIP=0

# Self-healing sysctl applicator
apply_sysctl() {
  key="$1"
  expected="$2"
  path="/proc/sys/$(echo "$key" | tr '.' '/')"

  if [ ! -e "$path" ]; then
    printf "[SKIP] %-38s | Not supported by this kernel\n" "$key"
    SKIP=$((SKIP + 1))
    return
  fi

  # Attempt 1: Standard sysctl
  sysctl -w "$key=$expected" >/dev/null 2>&1
  actual=$(tr -s '[:space:]' ' ' < "$path" 2>/dev/null | sed 's/^ //;s/ $//')

  if [ "$actual" = "$expected" ]; then
    printf "[ OK ] %-38s | Set: %s\n" "$key" "$actual"
    PASS=$((PASS + 1))
    return
  fi

  # Attempt 2: Self-heal via direct /proc/sys write with chmod fallback
  chmod 644 "$path" 2>/dev/null
  if echo "$expected" > "$path" 2>/dev/null; then
    actual=$(tr -s '[:space:]' ' ' < "$path" 2>/dev/null | sed 's/^ //;s/ $//')
    if [ "$actual" = "$expected" ]; then
      printf "[FIX ] %-38s | Healed via direct write: %s\n" "$key" "$actual"
      FIXED=$((FIXED + 1))
      return
    fi
  fi

  # Attempt 3: Handle multi-value or kernel-clamped ranges gracefully
  if [ -n "$actual" ]; then
    printf "[WARN] %-38s | Wanted: %s | Kernel kept: %s\n" "$key" "$expected" "$actual"
  else
    printf "[ERR ] %-38s | Read-only or locked by SELinux/Kernel\n" "$key"
  fi
  FAIL=$((FAIL + 1))
}

# Self-healing sysfs applicator
apply_sysfs() {
  label="$1"
  path="$2"
  expected="$3"

  if [ ! -e "$path" ]; then
    printf "[SKIP] %-38s | Path missing\n" "$label"
    SKIP=$((SKIP + 1))
    return
  fi

  # Attempt 1: Direct write
  echo "$expected" > "$path" 2>/dev/null
  actual=$(cat "$path" 2>/dev/null)
  if echo "$actual" | grep -qw "$expected"; then
    printf "[ OK ] %-38s | Set: %s\n" "$label" "$expected"
    PASS=$((PASS + 1))
    return
  fi

  # Attempt 2: Self-heal permissions & retry
  orig_perm=$(stat -c "%a" "$path" 2>/dev/null)
  chmod 666 "$path" 2>/dev/null
  echo "$expected" > "$path" 2>/dev/null
  [ -n "$orig_perm" ] && chmod "$orig_perm" "$path" 2>/dev/null

  actual=$(cat "$path" 2>/dev/null)
  if echo "$actual" | grep -qw "$expected"; then
    printf "[FIX ] %-38s | Healed after permission unlock: %s\n" "$label" "$expected"
    FIXED=$((FIXED + 1))
    return
  fi

  printf "[WARN] %-38s | Wanted: %s | Locked at: %s\n" "$label" "$expected" "$actual"
  FAIL=$((FAIL + 1))
}

echo ""
echo "========================================================================="
echo " 1. NETWORK QUEUES, UDP/TCP BUFFERS, FRAGMENTATION & SOFTIRQ RECOVERY"
echo "========================================================================="
apply_sysctl "net.core.default_qdisc" "fq_codel"
apply_sysctl "net.ipv4.tcp_congestion_control" "cubic"
apply_sysctl "net.ipv4.tcp_fastopen" "3"
apply_sysctl "net.ipv4.tcp_slow_start_after_idle" "0"
apply_sysctl "net.ipv4.tcp_no_metrics_save" "1"
apply_sysctl "net.ipv4.tcp_window_scaling" "1"
apply_sysctl "net.ipv4.tcp_timestamps" "1"
apply_sysctl "net.ipv4.tcp_sack" "1"
apply_sysctl "net.ipv4.tcp_autocorking" "1"
apply_sysctl "net.ipv4.tcp_fin_timeout" "15"
apply_sysctl "net.ipv4.tcp_tw_reuse" "2"
apply_sysctl "net.core.netdev_max_backlog" "1500"
apply_sysctl "net.core.somaxconn" "512"
apply_sysctl "net.ipv4.tcp_max_syn_backlog" "512"
apply_sysctl "net.core.rmem_default" "131072"
apply_sysctl "net.core.wmem_default" "65536"
apply_sysctl "net.core.rmem_max" "2097152"
apply_sysctl "net.core.wmem_max" "1048576"
apply_sysctl "net.core.optmem_max" "65536"
apply_sysctl "net.ipv4.tcp_rmem" "4096 87380 2097152"
apply_sysctl "net.ipv4.tcp_wmem" "4096 65536 1048576"
apply_sysctl "net.ipv4.tcp_retries2" "6"
apply_sysctl "net.ipv4.tcp_syn_retries" "3"
apply_sysctl "net.ipv4.tcp_synack_retries" "3"
apply_sysctl "net.ipv4.tcp_early_retrans" "3"
apply_sysctl "net.ipv4.tcp_frto" "2"
apply_sysctl "net.ipv4.tcp_mtu_probing" "1"
apply_sysctl "net.ipv4.tcp_ecn" "0"

# UDP, Reordering, Orphans & SoftIRQ Budget Tweaks
apply_sysctl "net.ipv4.udp_rmem_min" "16384"
apply_sysctl "net.ipv4.udp_wmem_min" "16384"
apply_sysctl "net.ipv4.tcp_reordering" "6"
apply_sysctl "net.ipv4.tcp_max_orphans" "8192"
apply_sysctl "net.core.netdev_budget" "300"
apply_sysctl "net.core.netdev_budget_usecs" "4000"

# Queue, Fragmentation Buffer & Neighbor GC Limits
apply_sysctl "net.unix.max_dgram_qlen" "64"
apply_sysctl "net.ipv4.tcp_limit_output_bytes" "131072"
apply_sysctl "net.ipv4.ipfrag_low_thresh" "196608"
apply_sysctl "net.ipv4.ipfrag_high_thresh" "262144"
apply_sysctl "net.ipv6.ip6frag_low_thresh" "196608"
apply_sysctl "net.ipv6.ip6frag_high_thresh" "262144"
apply_sysctl "net.ipv4.neigh.default.gc_thresh1" "64"
apply_sysctl "net.ipv4.neigh.default.gc_thresh2" "256"
apply_sysctl "net.ipv4.neigh.default.gc_thresh3" "512"

echo ""
echo "--- Interface Driver Queues (txqueuelen = 300) ---"
for iface in wlan0 p2p0 rmnet_data0 rmnet_data1 rmnet_data2 r_rmnet_data0 r_rmnet_data1; do
  if [ -d "/sys/class/net/$iface" ]; then
    if ip link set dev "$iface" txqueuelen 300 2>/dev/null; then
      qlen=$(cat "/sys/class/net/$iface/tx_queue_len" 2>/dev/null)
      printf "[ OK ] %-38s | txqueuelen: %s\n" "$iface" "$qlen"
      PASS=$((PASS + 1))
    else
      if echo "300" > "/sys/class/net/$iface/tx_queue_len" 2>/dev/null; then
        qlen=$(cat "/sys/class/net/$iface/tx_queue_len" 2>/dev/null)
        printf "[FIX ] %-38s | Healed via sysfs txqueuelen: %s\n" "$iface" "$qlen"
        FIXED=$((FIXED + 1))
      else
        printf "[ERR ] %-38s | Failed to set txqueuelen\n" "$iface"
        FAIL=$((FAIL + 1))
      fi
    fi
  else
    printf "[SKIP] %-38s | Interface not present\n" "$iface"
    SKIP=$((SKIP + 1))
  fi
done

echo ""
echo "========================================================================="
echo " 2. STORAGE I/O AUTO-DETECTION (scheduler=none, nr=128, ra=128, iostats=0)"
echo "========================================================================="
for qdir in /sys/block/*/queue; do
  [ -d "$qdir" ] || continue
  dev=$(echo "$qdir" | cut -d'/' -f4)

  case "$dev" in
    loop*|ram*|zram*|dm-*) continue ;;
  esac

  if [ -e "$qdir/scheduler" ]; then
    if grep -qw "none" "$qdir/scheduler" 2>/dev/null; then
      apply_sysfs "$dev -> scheduler" "$qdir/scheduler" "none"
    elif grep -qw "noop" "$qdir/scheduler" 2>/dev/null; then
      apply_sysfs "$dev -> scheduler (fallback)" "$qdir/scheduler" "noop"
    fi
  fi
  apply_sysfs "$dev -> nr_requests" "$qdir/nr_requests" "128"
  apply_sysfs "$dev -> read_ahead_kb" "$qdir/read_ahead_kb" "128"
  apply_sysfs "$dev -> iostats" "$qdir/iostats" "0"
done

echo ""
echo "========================================================================="
echo " 3. VIRTUAL MEMORY, WRITEBACK & KERNEL OVERHEAD"
echo "========================================================================="
apply_sysctl "vm.dirty_background_bytes" "0"
apply_sysctl "vm.dirty_ratio" "10"
apply_sysctl "vm.dirty_expire_centisecs" "1000"
apply_sysctl "vm.dirty_writeback_centisecs" "500"
apply_sysctl "vm.stat_interval" "10"
apply_sysctl "vm.vfs_cache_pressure" "100"
apply_sysctl "vm.swappiness" "100"
apply_sysctl "vm.min_free_kbytes" "32768"
apply_sysctl "vm.extra_free_kbytes" "16384"
apply_sysctl "vm.admin_reserve_kbytes" "8192"
apply_sysctl "vm.user_reserve_kbytes" "109587"
apply_sysctl "kernel.timer_migration" "1"
apply_sysctl "kernel.random.read_wakeup_threshold" "64"
apply_sysctl "kernel.random.write_wakeup_threshold" "128"

echo ""
echo "========================================================================="
echo " 4. WALT GOVERNOR, ADRENO GPU (KGSL) & GLOBAL UCLAMP"
echo "========================================================================="
walt_found=0
for wdir in /sys/devices/system/cpu/cpufreq/policy*/walt; do
  [ -d "$wdir" ] || continue
  walt_found=1
  pol=$(echo "$wdir" | cut -d'/' -f7)
  apply_sysfs "$pol -> rtg_boost_freq" "$wdir/rtg_boost_freq" "1228800"
  apply_sysfs "$pol -> down_rate_limit_us" "$wdir/down_rate_limit_us" "0"
  apply_sysfs "$pol -> up_rate_limit_us" "$wdir/up_rate_limit_us" "0"
  apply_sysfs "$pol -> hispeed_load" "$wdir/hispeed_load" "90"
  apply_sysfs "$pol -> hispeed_freq" "$wdir/hispeed_freq" "1516800"
done

if [ "$walt_found" -eq 0 ]; then
  printf "[SKIP] %-38s | WALT governor directories not present\n" "cpufreq/walt"
  SKIP=$((SKIP + 1))
fi

GPU_DIR="/sys/class/kgsl/kgsl-3d0"
if [ -d "$GPU_DIR" ]; then
  apply_sysfs "kgsl-3d0 -> idle_timer" "$GPU_DIR/idle_timer" "100"
  apply_sysfs "kgsl-3d0 -> bus_split" "$GPU_DIR/bus_split" "0"
else
  printf "[SKIP] %-38s | Adreno kgsl-3d0 sysfs not found\n" "kgsl-3d0"
  SKIP=$((SKIP + 1))
fi

apply_sysctl "kernel.sched_util_clamp_max" "1024"
apply_sysctl "kernel.sched_util_clamp_min" "1024"

echo ""
echo "========================================================================="
echo " 5. UX/GPU CGROUP ISOLATION & BACKGROUND DAEMON PINNING"
echo "========================================================================="
if [ ! -d "/dev/cpuctl/ux_critical" ]; then
  if mkdir -p /dev/cpuctl/ux_critical 2>/dev/null; then
    printf "[FIX ] %-38s | Created missing cgroup directory\n" "ux_critical"
    FIXED=$((FIXED + 1))
  else
    printf "[ERR ] %-38s | Failed to create cgroup directory\n" "ux_critical"
    FAIL=$((FAIL + 1))
  fi
fi

apply_sysfs "ux_critical -> latency_sensitive" "/dev/cpuctl/ux_critical/cpu.uclamp.latency_sensitive" "1"
apply_sysfs "ux_critical -> uclamp.min" "/dev/cpuctl/ux_critical/cpu.uclamp.min" "0.15"

ps_ret="$(ps -Ao pid,args 2>/dev/null || ps -A)"
push_group() {
  target="$1"; ctl="$2"; set="$3"
  pids=$(echo "$ps_ret" | grep -E "$target" | grep -v grep | awk '{print $1}')
  if [ -z "$pids" ]; then
    printf "[SKIP] %-38s | Process not running\n" "$target"
    SKIP=$((SKIP + 1))
    return
  fi
  moved=0; locked=0
  for p in $pids; do
    for t in /proc/$p/task/*; do
      [ -e "$t" ] || continue
      tid="${t##*/}"
      if echo "$tid" > "/dev/cpuctl/$ctl/tasks" 2>/dev/null; then
        echo "$tid" > "/dev/cpuset/$set/tasks" 2>/dev/null
        moved=$((moved + 1))
      else
        locked=$((locked + 1))
      fi
    done
  done
  printf "[ OK ] %-38s | Moved: %-3d -> %-11s (Locked: %d)\n" "$target" "$moved" "$ctl" "$locked"
  PASS=$((PASS + 1))
}

for proc in surfaceflinger composer-service allocator-service kgsl-events kgsl_worker_thr crtc_commit crtc_event pp_event; do
  push_group "$proc" "ux_critical" "foreground"
done

for bg in atrace logd traced statsd tombstoned diag_mdlog diag-router subsystem_ramdump f2fs_gc kgsl_low_prio memtrack; do
  push_group "$bg" "background" "background"
done

UX_COUNT=$(wc -l < /dev/cpuctl/ux_critical/tasks 2>/dev/null | tr -d ' ' || echo "0")
echo "UX_THREAD_COUNT:$UX_COUNT"
'@

    Write-Log "Executing combined tuning payload on device..." "INFO" "Cyan"

    $cleanScript = $androidScript -replace "`r`n", "`n"
    $cleanScript | adb shell "su -s /system/bin/sh" 2>&1 | ForEach-Object {
        $line = $_.ToString()

        if ($line -match "^UX_THREAD_COUNT:(\d+)") {
            $Stats.UXThreads = $matches[1]
            return
        }

        Add-Content -Path $LogFile -Value $line -Encoding UTF8

        if ($line -match "^\[ OK \]") {
            $Stats.OK++
            Write-Host $line -ForegroundColor Green
        } elseif ($line -match "^\[FIX \]") {
            $Stats.FIXED++
            Write-Host $line -ForegroundColor Cyan
        } elseif ($line -match "^\[WARN\]") {
            $Stats.WARN++
            Write-Host $line -ForegroundColor Yellow
        } elseif ($line -match "^\[ERR \]") {
            $Stats.ERR++
            Write-Host $line -ForegroundColor Red
        } elseif ($line -match "^\[SKIP\]") {
            $Stats.SKIP++
            Write-Host $line -ForegroundColor DarkGray
        } elseif ($line -match "^===") {
            Write-Host $line -ForegroundColor Magenta
        } else {
            Write-Host $line -ForegroundColor White
        }
    }

    # 5. Final Scan Completed & Statistics Dashboard
    $Duration = [math]::Round(((Get-Date) - $Stats.StartTime).TotalSeconds, 2)
    $TotalEvaluated = $Stats.OK + $Stats.FIXED + $Stats.SKIP + $Stats.WARN + $Stats.ERR
    $EffectiveSuccess = $Stats.OK + $Stats.FIXED
    $ActivePool = $TotalEvaluated - $Stats.SKIP
    $SuccessRate = if ($ActivePool -gt 0) { [math]::Round(($EffectiveSuccess / $ActivePool) * 100, 1) } else { 0 }

    $summaryLines = @(
        "",
        "=========================================================================",
        "               SCAN COMPLETED - FINAL OPTIMIZATION STATISTICS            ",
        "=========================================================================",
        "  Target Device       : $($Stats.DeviceModel) (Android $($Stats.AndroidVer))",
        "  Kernel Version      : $($Stats.KernelVer)",
        "  Execution Time      : ${Duration}s",
        "  -----------------------------------------------------------------------",
        "  Total Parameters    : $TotalEvaluated checked ($ActivePool supported by kernel)",
        "  [ OK ] Applied      : $($Stats.OK)",
        "  [FIX ] Self-Healed  : $($Stats.FIXED)",
        "  [SKIP] Unsupported  : $($Stats.SKIP)",
        "  [WARN] Kernel Clamped: $($Stats.WARN)",
        "  [ERR ] Locked/Failed: $($Stats.ERR)",
        "  -----------------------------------------------------------------------",
        "  Effective Success   : $SuccessRate% ($EffectiveSuccess / $ActivePool supported items)",
        "  UX Critical Cgroup  : $($Stats.UXThreads) threads isolated",
        "  Full Log Saved To   : $LogFile",
        "========================================================================="
    )

    foreach ($sLine in $summaryLines) {
        Add-Content -Path $LogFile -Value $sLine -Encoding UTF8
        if ($sLine -match "SCAN COMPLETED") {
            Write-Host $sLine -ForegroundColor Green
        } elseif ($sLine -match "\[ OK \]|Effective Success|UX Critical") {
            Write-Host $sLine -ForegroundColor Cyan
        } elseif ($sLine -match "\[WARN\]") {
            Write-Host $sLine -ForegroundColor Yellow
        } elseif ($sLine -match "\[ERR \]") {
            Write-Host $sLine -ForegroundColor Red
        } else {
            Write-Host $sLine -ForegroundColor White
        }
    }
}
catch {
    Write-Log $_ "FATAL" "Red"
}
finally {
    Write-Host ""
    Write-Host "Press ENTER to close this window..." -ForegroundColor Yellow -NoNewline
    $null = Read-Host
}