#!/bin/bash

# ==============================================================================
# Java Memory Monitor Script (pidstat Version - Simplified)
# Purpose: Monitor Java process memory and performance metrics using pidstat
#          Output to CSV file with log rotation/purge
# ==============================================================================

# Default Configuration: Log rotation and retention settings
LOG_ROTATION_HOURS=${LOG_ROTATION_HOURS:-12}      # Rotate logs every 12 hours
LOG_RETENTION_DAYS=${LOG_RETENTION_DAYS:-7}       # Purge logs older than 7 days
LOG_DIR=${LOG_DIR:-"./memory_monitor_logs"}       # Log directory

# Function to display help
show_help() {
    cat << EOF
╔════════════════════════════════════════════════════════════════════════════╗
║         Java Memory Monitor Script (pidstat Version)                       ║
╚════════════════════════════════════════════════════════════════════════════╝

USAGE:
    $0 [OPTIONS] <PID>

REQUIRED:
    <PID>                              Process ID of Java application to monitor

OPTIONS:
    --interval SECONDS                 Sampling interval in seconds (default: 5)
    --logs_folder DIR                  Output directory (default: ./memory_monitor_logs)
    --logs_rotation_hours HOURS        Log rotation interval in hours (default: 12)
    --logs_retention_days DAYS         Log retention in days (default: 7)
    -h, --help                         Display this help message

EXAMPLES:
    # Monitor PID 12345 with default settings
    $0 12345

    # Monitor PID 12345 with 10-second interval and custom output directory
    $0 --interval 10 --logs_folder ./my_logs 12345

    # Monitor with 6-hour rotation and 14-day retention
    $0 --logs_rotation_hours 6 --logs_retention_days 14 12345

    # Monitor with all custom settings
    $0 --interval 10 --logs_folder ./my_logs --logs_rotation_hours 6 --logs_retention_days 14 12345

ENVIRONMENT VARIABLES:
    You can also set these environment variables before running:
    
    export LOG_ROTATION_HOURS=6      # Rotate logs every 6 hours
    export LOG_RETENTION_DAYS=14     # Keep logs for 14 days
    export LOG_DIR=/var/log/monitor  # Set custom log directory
    $0 12345

REQUIREMENTS:
    - pidstat command (install sysstat package)
      Ubuntu/Debian: sudo apt-get install sysstat
      CentOS/RHEL:   sudo yum install sysstat
      macOS:         brew install sysstat

OUTPUT FILES:
    - CSV file:  mem_monitor_pidstat_<PID>.csv
    
    Rotated files are archived with timestamp suffix:
    - mem_monitor_pidstat_<PID>_YYYYMMDD_HHMMSS.csv

MONITORING METRICS:
    - Timestamp:            Date and time of measurement
    - PID:                  Process ID
    - VSIZE_KB:             Virtual memory size in KB
    - RSS_KB:               Resident Set Size (physical memory) in KB
    - Memory%:              Memory usage percentage
    - CPU%:                 CPU usage percentage
    - CPU_Time:             Total CPU time used (HH:MM:SS)
    - MinFlt/s:             Minor page faults per second
    - MajFlt/s:             Major page faults per second

EOF
}

# Parse command line arguments
INTERVAL=5
OUTPUT_DIR=""
PID=""

while [[ $# -gt 0 ]]; do
    case $1 in
        -h|--help)
            show_help
            exit 0
            ;;
        --interval)
            INTERVAL="$2"
            shift 2
            ;;
        --logs_folder)
            OUTPUT_DIR="$2"
            shift 2
            ;;
        --logs_rotation_hours)
            LOG_ROTATION_HOURS="$2"
            shift 2
            ;;
        --logs_retention_days)
            LOG_RETENTION_DAYS="$2"
            shift 2
            ;;
        -*)
            echo "Error: Unknown option $1"
            show_help
            exit 1
            ;;
        *)
            PID="$1"
            shift
            ;;
    esac
done

# Check if PID is provided
if [ -z "$PID" ]; then
    echo "Error: PID is required"
    echo ""
    show_help
    exit 1
fi

# Set OUTPUT_DIR to default if not specified
OUTPUT_DIR=${OUTPUT_DIR:-$LOG_DIR}

# Ensure output directory exists
mkdir -p "$OUTPUT_DIR" 2>/dev/null
if [ ! -d "$OUTPUT_DIR" ]; then
    echo "Error: Cannot create output directory: $OUTPUT_DIR"
    exit 1
fi

# Check if PID exists
if ! ps -p $PID > /dev/null 2>&1; then
    echo "Error: Process with PID $PID not found!"
    exit 1
fi

# Check if pidstat is available
if ! command -v pidstat &> /dev/null; then
    echo "Error: pidstat command not found. Please install sysstat package:"
    echo "  Ubuntu/Debian: sudo apt-get install sysstat"
    echo "  CentOS/RHEL:   sudo yum install sysstat"
    echo "  macOS:         brew install sysstat"
    exit 1
fi

# Initialize CSV file
CSV_FILE="${OUTPUT_DIR}/mem_monitor_pidstat_${PID}.csv"
ROTATION_MARKER="${OUTPUT_DIR}/.rotation_time_pidstat_${PID}"

echo "╔════════════════════════════════════════════════════════════════╗"
echo "║ Starting Memory Monitor (pidstat - CSV Only)                  ║"
echo "╚════════════════════════════════════════════════════════════════╝"
echo "Process ID:             $PID"
echo "Sampling interval:      ${INTERVAL} seconds"
echo "Log rotation interval:  ${LOG_ROTATION_HOURS} hours"
echo "Log retention:          ${LOG_RETENTION_DAYS} days"
echo "Output directory:       ${OUTPUT_DIR}"
echo ""
echo "Press Ctrl+C to stop monitoring."
echo ""

# Function to rotate CSV if needed
rotate_csv_if_needed() {
    local current_time=$(date +%s)
    local rotation_interval=$((LOG_ROTATION_HOURS * 3600))
    
    # Initialize rotation marker if it doesn't exist
    if [ ! -f "$ROTATION_MARKER" ]; then
        echo "$current_time" > "$ROTATION_MARKER"
        return
    fi
    
    local last_rotation=$(cat "$ROTATION_MARKER")
    local time_since_rotation=$((current_time - last_rotation))
    
    # If rotation interval has passed, rotate CSV
    if [ $time_since_rotation -ge $rotation_interval ]; then
        local rotation_timestamp=$(date -d @$last_rotation "+%Y%m%d_%H%M%S" 2>/dev/null || date -jf %s $last_rotation "+%Y%m%d_%H%M%S" 2>/dev/null)
        
        # Rotate CSV file
        if [ -f "$CSV_FILE" ]; then
            mv "$CSV_FILE" "${CSV_FILE%.csv}_${rotation_timestamp}.csv"
        fi
        
        # Write CSV header for new file
        write_csv_header
        
        # Update rotation marker
        echo "$current_time" > "$ROTATION_MARKER"
        
        echo "[$(date '+%Y-%m-%d %H:%M:%S')] CSV rotation completed. Old files archived."
    fi
    
    # Purge old CSV files
    purge_old_csv
}

# Function to write CSV header with descriptions
write_csv_header() {
    cat > "$CSV_FILE" << 'EOF'
# Timestamp: Date and time of measurement (YYYY-MM-DD HH:MM:SS)
# PID: Process ID
# VSIZE_KB: Virtual memory size in kilobytes
# RSS_KB: Resident Set Size (physical memory in RAM) in kilobytes
# Memory%: Memory usage as percentage of total system memory
# CPU%: CPU usage percentage
# CPU_Time: Total CPU time used in HH:MM:SS format
# MinFlt/s: Minor page faults per second (resolved from page cache)
# MajFlt/s: Major page faults per second (resolved from disk)
Timestamp,PID,VSIZE_KB,RSS_KB,Memory%,CPU%,CPU_Time,MinFlt/s,MajFlt/s
EOF
}

# Function to purge old CSV files older than retention days
purge_old_csv() {
    local cutoff_date=$(date -d "$LOG_RETENTION_DAYS days ago" "+%Y%m%d" 2>/dev/null || date -v-${LOG_RETENTION_DAYS}d "+%Y%m%d" 2>/dev/null)
    
    # Find and remove old rotated CSV files
    find "$OUTPUT_DIR" -type f \( -name "mem_monitor_pidstat_${PID}_*" \) 2>/dev/null | while read file; do
        local file_date=$(stat -c %y "$file" 2>/dev/null | cut -d' ' -f1 | tr -d '-' || stat -f %Sm -t "%Y%m%d" "$file" 2>/dev/null)
        if [ ! -z "$file_date" ] && [ "$file_date" -lt "$cutoff_date" ]; then
            rm -f "$file"
            echo "[$(date '+%Y-%m-%d %H:%M:%S')] Purged old CSV: $(basename $file)"
        fi
    done
}

# Write CSV header
write_csv_header

# Trap Ctrl+C for graceful exit
trap 'echo ""; echo "Monitoring stopped. CSV saved to ${CSV_FILE}"; exit 0' SIGINT SIGTERM

# Main monitoring loop
while true; do
    # 1. Check if PID is still alive
    if ! ps -p $PID > /dev/null 2>&1; then
        echo "Process with PID $PID has terminated. Stopping monitor."
        break
    fi

    # 2. Check for CSV rotation
    rotate_csv_if_needed

    TIMESTAMP=$(date "+%Y-%m-%d %H:%M:%S")

    # 3. Capture pidstat memory metrics with -r option
    # pidstat -r: Shows memory data (minflt/s, majflt/s, VSIZE, RSS, %MEM)
    # Format: UID PID minflt/s majflt/s VSIZE RSS %MEM Command
    PIDSTAT_MEM_OUT=$(pidstat -r -p $PID 1 1 2>/dev/null | tail -n 1)
    
    # 4. Capture pidstat CPU metrics (standard output)
    # Format: UID PID %usr %system %guest %wait %CPU CPU Command
    PIDSTAT_CPU_OUT=$(pidstat -p $PID 1 1 2>/dev/null | tail -n 1)

    if [ -n "$PIDSTAT_MEM_OUT" ] && [ -n "$PIDSTAT_CPU_OUT" ]; then
        # Parse memory data from pidstat -r output
        # Fields: 1=UID, 2=PID, 3=minflt/s, 4=majflt/s, 5=VSIZE, 6=RSS, 7=%MEM, 8+=Command
        MINFLT=$(echo $PIDSTAT_MEM_OUT | awk '{print $3}')
        MAJFLT=$(echo $PIDSTAT_MEM_OUT | awk '{print $4}')
        VSIZE=$(echo $PIDSTAT_MEM_OUT | awk '{print $5}')
        RSS=$(echo $PIDSTAT_MEM_OUT | awk '{print $6}')
        MEM_PERCENT=$(echo $PIDSTAT_MEM_OUT | awk '{print $7}')
        
        # Parse CPU data from standard pidstat output
        # Fields: 1=UID, 2=PID, 3=%usr, 4=%system, 5=%guest, 6=%wait, 7=%CPU, 8=CPU, 9+=Command
        CPU_PERCENT=$(echo $PIDSTAT_CPU_OUT | awk '{print $7}')
        
        # Get CPU time from /proc filesystem
        if [ -f "/proc/$PID/stat" ]; then
            PROC_STAT=$(cat /proc/$PID/stat)
            # Extract utime (field 14) and stime (field 15) in jiffies
            UTIME=$(echo $PROC_STAT | awk '{print $14}')
            STIME=$(echo $PROC_STAT | awk '{print $15}')
            
            # Convert jiffies to seconds (assuming 100 jiffies/sec on most systems)
            TOTAL_SECS=$(( (UTIME + STIME) / 100 ))
            CPU_TIME_HOURS=$((TOTAL_SECS / 3600))
            CPU_TIME_MINS=$(( (TOTAL_SECS % 3600) / 60 ))
            CPU_TIME_SECS=$((TOTAL_SECS % 60))
            CPU_TIME=$(printf "%02d:%02d:%02d" $CPU_TIME_HOURS $CPU_TIME_MINS $CPU_TIME_SECS)
        else
            CPU_TIME="N/A"
        fi

        # Write to CSV (append, skip header lines)
        echo "${TIMESTAMP},${PID},${VSIZE},${RSS},${MEM_PERCENT},${CPU_PERCENT},${CPU_TIME},${MINFLT},${MAJFLT}" >> "$CSV_FILE"
    else
        echo "Error: Failed to retrieve pidstat data for PID $PID"
        echo "${TIMESTAMP},${PID},N/A,N/A,N/A,N/A,N/A,N/A,N/A" >> "$CSV_FILE"
    fi

    sleep $INTERVAL
done
