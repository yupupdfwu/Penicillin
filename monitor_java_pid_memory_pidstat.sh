#!/bin/bash

# ==============================================================================
# Java Memory Monitor Script (pidstat Version)
# Purpose: Monitor Java process memory and performance metrics using pidstat
#          Output to CSV and formatted log files with log rotation/purge
# ==============================================================================

# Configuration: Log rotation and retention settings
LOG_ROTATION_HOURS=${LOG_ROTATION_HOURS:-12}      # Rotate logs every 12 hours
LOG_RETENTION_DAYS=${LOG_RETENTION_DAYS:-7}       # Purge logs older than 7 days
LOG_DIR=${LOG_DIR:-"./memory_monitor_logs"}       # Log directory

# Check arguments
if [ "$#" -lt 1 ]; then
    echo "Usage: $0 <PID> [sampling interval in seconds (default 5)] [output directory (default ./memory_monitor_logs)]"
    echo "Example: $0 12345 5 ./my_logs"
    echo ""
    echo "Note: This version uses pidstat for better performance metrics."
    echo "      Requires: sysstat package (pidstat, jstat commands)"
    exit 1
fi

PID=$1
INTERVAL=${2:-5}
OUTPUT_DIR=${3:-$LOG_DIR}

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

# Check if jstat is available (for GC metrics)
if ! command -v jstat &> /dev/null; then
    echo "Warning: jstat command not found. GC metrics will be unavailable."
    echo "         Please ensure JDK bin directory is in PATH."
    HAS_JSTAT=0
else
    HAS_JSTAT=1
fi

# Initialize log files
CSV_FILE="${OUTPUT_DIR}/mem_monitor_pidstat_${PID}.csv"
LOG_FILE="${OUTPUT_DIR}/mem_monitor_pidstat_${PID}.log"
ROTATION_MARKER="${OUTPUT_DIR}/.rotation_time_pidstat_${PID}"

echo "Starting memory monitor for PID: $PID (using pidstat)"
echo "Sampling interval: ${INTERVAL} seconds"
echo "Log rotation interval: ${LOG_ROTATION_HOURS} hours"
echo "Log retention: ${LOG_RETENTION_DAYS} days"
echo "Output directory: ${OUTPUT_DIR}"
echo "GC metrics available: $([ $HAS_JSTAT -eq 1 ] && echo 'Yes' || echo 'No')"
echo "Press Ctrl+C to stop monitoring."
echo ""

# Function to write formatted log entry
write_log_entry() {
    local timestamp=$1
    local vsize=$2
    local rss=$3
    local mem_percent=$4
    local cpu_percent=$5
    local cpu_time=$6
    local page_faults=$7
    local ygc=$8
    local fgc=$9
    local eu=${10}
    local ec=${11}
    local ou=${12}
    local oc=${13}
    local mu=${14}
    local mc=${15}
    
    # Calculate memory percentages for heap
    local eden_usage="N/A"
    local old_usage="N/A"
    local heap_total="N/A"
    local heap_used="N/A"
    
    if [ "$ec" != "N/A" ] && [ "$ec" != "0" ]; then
        eden_usage=$(echo "scale=1; ($eu / $ec) * 100" | bc 2>/dev/null || echo "N/A")
    fi
    
    if [ "$oc" != "N/A" ] && [ "$oc" != "0" ]; then
        old_usage=$(echo "scale=1; ($ou / $oc) * 100" | bc 2>/dev/null || echo "N/A")
    fi
    
    if [ "$ec" != "N/A" ] && [ "$oc" != "N/A" ]; then
        heap_used=$(echo "scale=0; ($eu + $ou) / 1024" | bc 2>/dev/null || echo "N/A")
        heap_total=$(echo "scale=0; ($ec + $oc) / 1024" | bc 2>/dev/null || echo "N/A")
    fi
    
    # Format log entry
    cat >> "$LOG_FILE" << EOF
[${timestamp}] ============================================================
Process ID: ${PID}

System Memory (from pidstat):
  - Virtual Memory (VSIZE): ${vsize} KB
  - Resident Memory (RSS):  ${rss} KB
  - Memory Usage:           ${mem_percent}%
  - CPU Usage:              ${cpu_percent}%
  - CPU Time (Total):       ${cpu_time} (HH:MM:SS format)
  - Page Faults:            ${page_faults}

EOF

    # Add heap memory info if available
    if [ $HAS_JSTAT -eq 1 ]; then
        cat >> "$LOG_FILE" << EOF
JVM Heap Memory (from jstat):
  - Eden Space:      ${eu} KB / ${ec} KB (${eden_usage}%)
  - Old Generation:  ${ou} KB / ${oc} KB (${old_usage}%)
  - Total Heap:      ${heap_used} MB / ${heap_total} MB
  - Metaspace Used:  ${mu} KB / ${mc} KB

Garbage Collection Events:
  - Young GC Count:  ${ygc}
  - Full GC Count:   ${fgc}

EOF
    fi

    cat >> "$LOG_FILE" << EOF
============================================================

EOF
}

# Function to rotate logs if needed
rotate_logs_if_needed() {
    local current_time=$(date +%s)
    local rotation_interval=$((LOG_ROTATION_HOURS * 3600))
    
    # Initialize rotation marker if it doesn't exist
    if [ ! -f "$ROTATION_MARKER" ]; then
        echo "$current_time" > "$ROTATION_MARKER"
        return
    fi
    
    local last_rotation=$(cat "$ROTATION_MARKER")
    local time_since_rotation=$((current_time - last_rotation))
    
    # If rotation interval has passed, rotate logs
    if [ $time_since_rotation -ge $rotation_interval ]; then
        local rotation_timestamp=$(date -d @$last_rotation "+%Y%m%d_%H%M%S" 2>/dev/null || date -jf %s $last_rotation "+%Y%m%d_%H%M%S" 2>/dev/null)
        
        # Rotate CSV and log files
        if [ -f "$CSV_FILE" ]; then
            mv "$CSV_FILE" "${CSV_FILE%.csv}_${rotation_timestamp}.csv"
        fi
        if [ -f "$LOG_FILE" ]; then
            mv "$LOG_FILE" "${LOG_FILE%.log}_${rotation_timestamp}.log"
        fi
        
        # Write CSV header for new file
        write_csv_header
        
        # Update rotation marker
        echo "$current_time" > "$ROTATION_MARKER"
        
        echo "[$(date '+%Y-%m-%d %H:%M:%S')] Log rotation completed. Old logs archived."
    fi
    
    # Purge old logs
    purge_old_logs
}

# Function to write CSV header
write_csv_header() {
    if [ $HAS_JSTAT -eq 1 ]; then
        echo "Timestamp,PID,VSIZE_KB,RSS_KB,Memory%,CPU%,CPU_Time,Page_Faults,YGC,FGC,EU_KB,EC_KB,OU_KB,OC_KB,MU_KB,MC_KB" > "$CSV_FILE"
    else
        echo "Timestamp,PID,VSIZE_KB,RSS_KB,Memory%,CPU%,CPU_Time,Page_Faults" > "$CSV_FILE"
    fi
}

# Function to purge logs older than retention days
purge_old_logs() {
    local cutoff_date=$(date -d "$LOG_RETENTION_DAYS days ago" "+%Y%m%d" 2>/dev/null || date -v-${LOG_RETENTION_DAYS}d "+%Y%m%d" 2>/dev/null)
    
    # Find and remove old rotated logs
    find "$OUTPUT_DIR" -type f \( -name "mem_monitor_pidstat_${PID}_*" \) 2>/dev/null | while read file; do
        local file_date=$(stat -c %y "$file" 2>/dev/null | cut -d' ' -f1 | tr -d '-' || stat -f %Sm -t "%Y%m%d" "$file" 2>/dev/null)
        if [ ! -z "$file_date" ] && [ "$file_date" -lt "$cutoff_date" ]; then
            rm -f "$file"
            echo "[$(date '+%Y-%m-%d %H:%M:%S')] Purged old log: $(basename $file)"
        fi
    done
}

# Write CSV header
write_csv_header

# Trap Ctrl+C for graceful exit
trap 'echo ""; echo "Monitoring stopped. Logs saved to ${OUTPUT_DIR}"; exit 0' SIGINT SIGTERM

# Main monitoring loop
while true; do
    # 1. Check if PID is still alive
    if ! ps -p $PID > /dev/null 2>&1; then
        echo "Process with PID $PID has terminated. Stopping monitor."
        break
    fi

    # 2. Check for log rotation
    rotate_logs_if_needed

    TIMESTAMP=$(date "+%Y-%m-%d %H:%M:%S")

    # 3. Capture pidstat metrics (one sample, no average)
    # pidstat -p <PID> <interval> <count>
    PIDSTAT_OUT=$(pidstat -p $PID 1 1 2>/dev/null | tail -n 1)

    if [ -n "$PIDSTAT_OUT" ]; then
        # Parse pidstat output
        # Format: %UID %USER %PID %usr %system %guest %wait %CPU %MEM VSIZE RSS Command
        # We need to extract: %CPU, %MEM, VSIZE, RSS, and calculate CPU_TIME, PAGE_FAULTS
        
        CPU_PERCENT=$(echo $PIDSTAT_OUT | awk '{print $9}')
        MEM_PERCENT=$(echo $PIDSTAT_OUT | awk '{print $10}')
        VSIZE=$(echo $PIDSTAT_OUT | awk '{print $11}')
        RSS=$(echo $PIDSTAT_OUT | awk '{print $12}')
        
        # Get detailed info from /proc filesystem
        if [ -f "/proc/$PID/stat" ]; then
            PROC_STAT=$(cat /proc/$PID/stat)
            # Extract utime and stime (in jiffies)
            UTIME=$(echo $PROC_STAT | awk '{print $14}')
            STIME=$(echo $PROC_STAT | awk '{print $15}')
            
            # Get page faults (minflt: field 10, majflt: field 12)
            MINFLT=$(echo $PROC_STAT | awk '{print $10}')
            MAJFLT=$(echo $PROC_STAT | awk '{print $12}')
            TOTAL_FAULTS=$((MINFLT + MAJFLT))
            
            # Convert jiffies to seconds (assuming 100 jiffies/sec on most systems)
            TOTAL_SECS=$(( (UTIME + STIME) / 100 ))
            CPU_TIME_HOURS=$((TOTAL_SECS / 3600))
            CPU_TIME_MINS=$(( (TOTAL_SECS % 3600) / 60 ))
            CPU_TIME_SECS=$((TOTAL_SECS % 60))
            CPU_TIME=$(printf "%02d:%02d:%02d" $CPU_TIME_HOURS $CPU_TIME_MINS $CPU_TIME_SECS)
        else
            CPU_TIME="N/A"
            TOTAL_FAULTS="N/A"
        fi

        # 4. Capture jstat metrics if available
        if [ $HAS_JSTAT -eq 1 ]; then
            JSTAT_OUT=$(jstat -gc $PID 2>/dev/null | tail -n 1)
            
            if [ -n "$JSTAT_OUT" ]; then
                EU=$(echo $JSTAT_OUT | awk '{print $6}')
                EC=$(echo $JSTAT_OUT | awk '{print $5}')
                OU=$(echo $JSTAT_OUT | awk '{print $8}')
                OC=$(echo $JSTAT_OUT | awk '{print $7}')
                MC=$(echo $JSTAT_OUT | awk '{print $9}')
                MU=$(echo $JSTAT_OUT | awk '{print $10}')
                YGC=$(echo $JSTAT_OUT | awk '{print $13}')
                FGC=$(echo $JSTAT_OUT | awk '{print $15}')
                
                # Write to CSV with jstat data
                echo "${TIMESTAMP},${PID},${VSIZE},${RSS},${MEM_PERCENT},${CPU_PERCENT},${CPU_TIME},${TOTAL_FAULTS},${YGC},${FGC},${EU},${EC},${OU},${OC},${MU},${MC}" >> "$CSV_FILE"
                
                # Write to formatted log
                write_log_entry "$TIMESTAMP" "$VSIZE" "$RSS" "$MEM_PERCENT" "$CPU_PERCENT" "$CPU_TIME" "$TOTAL_FAULTS" "$YGC" "$FGC" "$EU" "$EC" "$OU" "$OC" "$MU" "$MC"
            else
                # Write to CSV without jstat data
                echo "${TIMESTAMP},${PID},${VSIZE},${RSS},${MEM_PERCENT},${CPU_PERCENT},${CPU_TIME},${TOTAL_FAULTS}" >> "$CSV_FILE"
                
                # Write to formatted log
                write_log_entry "$TIMESTAMP" "$VSIZE" "$RSS" "$MEM_PERCENT" "$CPU_PERCENT" "$CPU_TIME" "$TOTAL_FAULTS" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A"
            fi
        else
            # Write to CSV without jstat data
            echo "${TIMESTAMP},${PID},${VSIZE},${RSS},${MEM_PERCENT},${CPU_PERCENT},${CPU_TIME},${TOTAL_FAULTS}" >> "$CSV_FILE"
            
            # Write to formatted log
            write_log_entry "$TIMESTAMP" "$VSIZE" "$RSS" "$MEM_PERCENT" "$CPU_PERCENT" "$CPU_TIME" "$TOTAL_FAULTS" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A"
        fi
    else
        echo "Error: Failed to retrieve pidstat data for PID $PID"
        if [ $HAS_JSTAT -eq 1 ]; then
            echo "${TIMESTAMP},${PID},N/A,N/A,N/A,N/A,N/A,N/A,N/A,N/A,N/A,N/A,N/A,N/A,N/A,N/A" >> "$CSV_FILE"
        else
            echo "${TIMESTAMP},${PID},N/A,N/A,N/A,N/A,N/A,N/A" >> "$CSV_FILE"
        fi
    fi

    sleep $INTERVAL
done
