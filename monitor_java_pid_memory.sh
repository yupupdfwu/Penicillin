#!/bin/bash

# ==============================================================================
# Java Memory Monitor Script
# Purpose: Periodically record Java PID's RES (RSS) memory and jstat GC/Heap 
#          status, output to CSV and formatted log files with log rotation
# ==============================================================================

# Configuration: Log rotation and retention settings
LOG_ROTATION_HOURS=${LOG_ROTATION_HOURS:-12}      # Rotate logs every 12 hours
LOG_RETENTION_DAYS=${LOG_RETENTION_DAYS:-7}       # Purge logs older than 7 days
LOG_DIR=${LOG_DIR:-"./memory_monitor_logs"}       # Log directory

# Check arguments
if [ "$#" -lt 1 ]; then
    echo "Usage: $0 <PID> [sampling interval in seconds (default 5)] [output directory (default ./memory_monitor_logs)]"
    echo "Example: $0 12345 5 ./my_logs"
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

# Check if jstat is available
if ! command -v jstat &> /dev/null; then
    echo "Warning: jstat command not found. Please ensure JDK bin directory is in PATH."
    exit 1
fi

# Initialize log files
CSV_FILE="${OUTPUT_DIR}/mem_monitor_${PID}.csv"
LOG_FILE="${OUTPUT_DIR}/mem_monitor_${PID}.log"
STATS_FILE="${OUTPUT_DIR}/mem_monitor_${PID}.stats"
ROTATION_MARKER="${OUTPUT_DIR}/.rotation_time_${PID}"

echo "Starting memory monitor for PID: $PID"
echo "Sampling interval: ${INTERVAL} seconds"
echo "Log rotation interval: ${LOG_ROTATION_HOURS} hours"
echo "Log retention: ${LOG_RETENTION_DAYS} days"
echo "Output directory: ${OUTPUT_DIR}"
echo "Press Ctrl+C to stop monitoring."
echo ""

# Function to write formatted log entry
write_log_entry() {
    local timestamp=$1
    local res_mb=$2
    local s0u=$3
    local s1u=$4
    local eu=$5
    local ec=$6
    local ou=$7
    local oc=$8
    local mu=$9
    local mc=${10}
    local ygc=${11}
    local fgc=${12}
    
    # Calculate memory percentages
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
Physical Memory (RES): ${res_mb} MB

Heap Memory Usage:
  - Eden Space:     ${eu} KB / ${ec} KB (${eden_usage}%)
  - Old Generation: ${ou} KB / ${oc} KB (${old_usage}%)
  - Total Heap:     ${heap_used} MB / ${heap_total} MB
  
Survivor Spaces:
  - S0 (Survivor 0): ${s0u} KB
  - S1 (Survivor 1): ${s1u} KB

Metaspace:
  - Used:     ${mu} KB
  - Capacity: ${mc} KB

Garbage Collection:
  - Young GC Count: ${ygc}
  - Full GC Count:  ${fgc}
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
        echo "Timestamp,PID,RES_MB,S0U_KB,S1U_KB,EU_KB,EC_KB,OU_KB,OC_KB,MU_KB,MC_KB,YGC,FGC" > "$CSV_FILE"
        
        # Update rotation marker
        echo "$current_time" > "$ROTATION_MARKER"
        
        echo "[$(date '+%Y-%m-%d %H:%M:%S')] Log rotation completed. Old logs archived."
    fi
    
    # Purge old logs
    purge_old_logs
}

# Function to purge logs older than retention days
purge_old_logs() {
    local cutoff_date=$(date -d "$LOG_RETENTION_DAYS days ago" "+%Y%m%d" 2>/dev/null || date -v-${LOG_RETENTION_DAYS}d "+%Y%m%d" 2>/dev/null)
    
    # Find and remove old rotated logs
    find "$OUTPUT_DIR" -type f \( -name "mem_monitor_${PID}_*" \) -newer "$OUTPUT_DIR/.rotation_time_${PID}" 2>/dev/null | while read file; do
        local file_date=$(stat -c %y "$file" 2>/dev/null | cut -d' ' -f1 | tr -d '-' || stat -f %Sm -t "%Y%m%d" "$file" 2>/dev/null)
        if [ ! -z "$file_date" ] && [ "$file_date" -lt "$cutoff_date" ]; then
            rm -f "$file"
            echo "[$(date '+%Y-%m-%d %H:%M:%S')] Purged old log: $(basename $file)"
        fi
    done
}

# Write CSV header
if [ ! -f "$CSV_FILE" ]; then
    echo "Timestamp,PID,RES_MB,S0U_KB,S1U_KB,EU_KB,EC_KB,OU_KB,OC_KB,MU_KB,MC_KB,YGC,FGC" > "$CSV_FILE"
fi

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

    # 3. Capture Linux RES (RSS) physical memory in MB
    RSS_KB=$(ps -o rss= -p $PID 2>/dev/null | tr -d ' ')
    if [ -n "$RSS_KB" ]; then
        RES_MB=$(echo "scale=2; $RSS_KB / 1024" | bc 2>/dev/null || echo "$((RSS_KB / 1024))")
    else
        RES_MB="N/A"
    fi

    # 4. Capture jstat -gc data
    # jstat -gc outputs two lines (header and values)
    JSTAT_OUT=$(jstat -gc $PID 2>/dev/null | tail -n 1)

    if [ -n "$JSTAT_OUT" ]; then
        # Parse jstat output fields
        # Field order follows standard JDK 8+: S0C S1C S0U S1U EC EU OC OU MC MU CCSC CCSU YGC YGCT FGC FGCT GCT
        S0U=$(echo $JSTAT_OUT | awk '{print $3}')
        S1U=$(echo $JSTAT_OUT | awk '{print $4}')
        EU=$(echo $JSTAT_OUT | awk '{print $6}')
        EC=$(echo $JSTAT_OUT | awk '{print $5}')
        OU=$(echo $JSTAT_OUT | awk '{print $8}')
        OC=$(echo $JSTAT_OUT | awk '{print $7}')
        MC=$(echo $JSTAT_OUT | awk '{print $9}')
        MU=$(echo $JSTAT_OUT | awk '{print $10}')
        YGC=$(echo $JSTAT_OUT | awk '{print $13}')
        FGC=$(echo $JSTAT_OUT | awk '{print $15}')

        # Write to CSV
        echo "${TIMESTAMP},${PID},${RES_MB},${S0U},${S1U},${EU},${EC},${OU},${OC},${MU},${MC},${YGC},${FGC}" >> "$CSV_FILE"
        
        # Write to formatted log
        write_log_entry "$TIMESTAMP" "$RES_MB" "$S0U" "$S1U" "$EU" "$EC" "$OU" "$OC" "$MU" "$MC" "$YGC" "$FGC"
    else
        # Write to CSV with N/A values
        echo "${TIMESTAMP},${PID},${RES_MB},N/A,N/A,N/A,N/A,N/A,N/A,N/A,N/A,N/A,N/A" >> "$CSV_FILE"
        
        # Write to formatted log
        write_log_entry "$TIMESTAMP" "$RES_MB" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A"
    fi

    sleep $INTERVAL
done
