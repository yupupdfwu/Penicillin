#!/bin/bash

################################################################################
# Java Process Monitor Script
# Description: Monitor Java process CPU, Memory, and OOM-related metrics
# Author: System Monitor
# Version: 1.2
################################################################################

# Removed 'set -e' to allow graceful error handling instead of immediate exit

# Default values
INTERVAL=60
OUTPUT_FOLDER="./java_monitor_logs"
ROTATE_HOURS=24
PURGE_DAYS=7
TARGET_PID=""

# Script variables
CURRENT_CSV_FILE=""
CSV_CREATION_TIME=""

################################################################################
# Function: Display usage information
################################################################################
usage() {
    cat << EOF
Usage: $0 -p <pid> [OPTIONS]

Required:
  -p, --pid <pid>                Target Java process ID to monitor

Optional:
  -i, --interval <seconds>       Monitoring interval in seconds (default: 60)
  -o, --output-folder <path>     Output folder for CSV files (default: ./java_monitor_logs)
  -r, --output-rotate-hours <n>  CSV rotation interval in hours (default: 24)
  -d, --output-purge-days <n>    Purge CSV files older than N days (default: 7)
  -h, --help                     Display this help message

Examples:
  $0 -p 12345
  $0 -p 12345 -i 30 -o /var/log/java_monitor -r 12 -d 14
  $0 --pid 12345 --interval 120 --output-folder /tmp/logs

EOF
    exit 1
}

################################################################################
# Function: Parse command line arguments
################################################################################
parse_arguments() {
    while [[ $# -gt 0 ]]; do
        case $1 in
            -p|--pid)
                TARGET_PID="$2"
                shift 2
                ;;
            -i|--interval)
                INTERVAL="$2"
                shift 2
                ;;
            -o|--output-folder)
                OUTPUT_FOLDER="$2"
                shift 2
                ;;
            -r|--output-rotate-hours)
                ROTATE_HOURS="$2"
                shift 2
                ;;
            -d|--output-purge-days)
                PURGE_DAYS="$2"
                shift 2
                ;;
            -h|--help)
                usage
                ;;
            *)
                echo "Error: Unknown option $1"
                usage
                ;;
        esac
    done

    # Validate required parameters
    if [[ -z "$TARGET_PID" ]]; then
        echo "Error: Target PID is required (-p or --pid)"
        usage
    fi

    # Validate PID is a number
    if ! [[ "$TARGET_PID" =~ ^[0-9]+$ ]]; then
        echo "Error: PID must be a valid number"
        exit 1
    fi

    # Validate interval
    if ! [[ "$INTERVAL" =~ ^[0-9]+$ ]] || [[ "$INTERVAL" -lt 1 ]]; then
        echo "Error: Interval must be a positive number"
        exit 1
    fi

    # Validate rotate hours
    if ! [[ "$ROTATE_HOURS" =~ ^[0-9]+$ ]] || [[ "$ROTATE_HOURS" -lt 1 ]]; then
        echo "Error: Rotate hours must be a positive number"
        exit 1
    fi

    # Validate purge days
    if ! [[ "$PURGE_DAYS" =~ ^[0-9]+$ ]] || [[ "$PURGE_DAYS" -lt 1 ]]; then
        echo "Error: Purge days must be a positive number"
        exit 1
    fi
}

################################################################################
# Function: Initialize output folder
################################################################################
init_output_folder() {
    if [[ ! -d "$OUTPUT_FOLDER" ]]; then
        mkdir -p "$OUTPUT_FOLDER" || {
            echo "[ERROR] Failed to create output folder: $OUTPUT_FOLDER"
            return 1
        }
        echo "[INFO] Created output folder: $OUTPUT_FOLDER"
    fi
}

################################################################################
# Function: Generate CSV filename with timestamp
################################################################################
generate_csv_filename() {
    local timestamp=$(date +"%Y%m%d_%H%M%S")
    echo "${OUTPUT_FOLDER}/java_monitor_${TARGET_PID}_${timestamp}.csv"
}

################################################################################
# Function: Write CSV header with configuration parameters
################################################################################
write_csv_header() {
    local csv_file="$1"
    
    cat >> "$csv_file" << EOF
# Java Process Monitoring Report
# Generated: $(date '+%Y-%m-%d %H:%M:%S')
# Configuration:
# - Target PID: ${TARGET_PID}
# - Monitoring Interval: ${INTERVAL} seconds
# - CSV Rotation: Every ${ROTATE_HOURS} hours
# - Auto Purge: Files older than ${PURGE_DAYS} days
# - Output Folder: ${OUTPUT_FOLDER}
#

Timestamp,PID,CPU_Usage_%,Memory_RSS_MB,Memory_VSZ_MB,Memory_Percentage_%,Threads_Count,File_Descriptors_Count,Java_Heap_Max_MB,Java_Heap_Used_MB,Java_Heap_Percentage_%,Process_Status,OOM_Likelihood_Score

EOF
}

################################################################################
# Function: Get current Unix timestamp
################################################################################
get_unix_timestamp() {
    date +%s 2>/dev/null || echo "0"
}

################################################################################
# Function: Check if CSV needs rotation
################################################################################
should_rotate_csv() {
    if [[ -z "$CSV_CREATION_TIME" ]]; then
        return 0
    fi
    
    local current_time=$(get_unix_timestamp)
    local elapsed_seconds=$((current_time - CSV_CREATION_TIME))
    local rotation_seconds=$((ROTATE_HOURS * 3600))
    
    if [[ $elapsed_seconds -ge $rotation_seconds ]]; then
        return 0
    else
        return 1
    fi
}

################################################################################
# Function: Create new CSV file if needed
################################################################################
create_or_rotate_csv() {
    if [[ -z "$CURRENT_CSV_FILE" ]] || should_rotate_csv; then
        CURRENT_CSV_FILE=$(generate_csv_filename)
        CSV_CREATION_TIME=$(get_unix_timestamp)
        write_csv_header "$CURRENT_CSV_FILE" || return 1
        echo "[INFO] Created/Rotated CSV file: $CURRENT_CSV_FILE"
    fi
}

################################################################################
# Function: Get CPU usage percentage
################################################################################
get_cpu_usage() {
    # Use ps command to get CPU usage
    local cpu=$(ps -p "$TARGET_PID" -o %cpu= 2>/dev/null || echo "0")
    # Remove leading/trailing spaces
    echo "$cpu" | xargs
}

################################################################################
# Function: Get memory information (RSS and VSZ in MB)
################################################################################
get_memory_info() {
    local mem_info=$(ps -p "$TARGET_PID" -o rss=,vsz=,pmem= 2>/dev/null || echo "0 0 0")
    # mem_info contains: RSS_KB VSZ_KB PMEM_PERCENT
    echo "$mem_info" | xargs
}

################################################################################
# Function: Get total system memory in KB
################################################################################
get_total_system_memory() {
    local total_mem=$(grep MemTotal /proc/meminfo 2>/dev/null | awk '{print $2}')
    echo "${total_mem:-0}"
}

################################################################################
# Function: Get process thread count
################################################################################
get_thread_count() {
    if [[ -f "/proc/${TARGET_PID}/status" ]]; then
        grep "Threads:" "/proc/${TARGET_PID}/status" 2>/dev/null | awk '{print $2}' || echo "0"
    else
        echo "0"
    fi
}

################################################################################
# Function: Get file descriptors count
################################################################################
get_fd_count() {
    if [[ -d "/proc/${TARGET_PID}/fd" ]]; then
        ls -1 "/proc/${TARGET_PID}/fd" 2>/dev/null | wc -l
    else
        echo "0"
    fi
}

################################################################################
# Function: Get Java heap information using jstat
################################################################################
get_java_heap_info() {
    # Try to get heap info from jstat if available
    if command -v jstat &> /dev/null; then
        local jstat_output=$(jstat -gc "$TARGET_PID" 2>/dev/null | tail -1)
        if [[ -n "$jstat_output" ]]; then
            # Parse heap information (S0C, S1C, S0U, S1U, EC, EU, OC, OU, MC, MU, CCSC, CCSU, YGC, YGCT, FGC, FGCT, GCT)
            local ou=$(echo "$jstat_output" | awk '{print $8}')  # Old space used (KB)
            local oc=$(echo "$jstat_output" | awk '{print $7}')  # Old space capacity (KB)
            # Convert to MB
            local heap_used_mb=$(echo "scale=2; $ou / 1024" | bc 2>/dev/null || echo "0")
            local heap_max_mb=$(echo "scale=2; $oc / 1024" | bc 2>/dev/null || echo "0")
            echo "$heap_max_mb $heap_used_mb"
        else
            echo "0 0"
        fi
    else
        echo "0 0"
    fi
}

################################################################################
# Function: Get process status
################################################################################
get_process_status() {
    if [[ -f "/proc/${TARGET_PID}/status" ]]; then
        grep "State:" "/proc/${TARGET_PID}/status" 2>/dev/null | awk '{print $2}' | head -1 || echo "Unknown"
    else
        echo "Unknown"
    fi
}

################################################################################
# Function: Calculate OOM likelihood score (0-100)
# Higher score means higher likelihood of OOM
################################################################################
calculate_oom_likelihood() {
    local mem_percent="$1"
    local heap_percent="$2"
    local oom_score=0
    
    # Validate inputs
    if [[ -z "$mem_percent" ]] || [[ -z "$heap_percent" ]]; then
        echo "0"
        return 0
    fi
    
    # Replace empty or zero values
    mem_percent=${mem_percent:-0}
    heap_percent=${heap_percent:-0}
    
    # Calculate OOM likelihood based on memory percentage
    # Score range: 0-100
    oom_score=$(echo "scale=0; $mem_percent * 0.6 + $heap_percent * 0.4" | bc 2>/dev/null || echo "0")
    
    # Convert to integer and cap score at 100
    oom_score=$(printf "%.0f" "$oom_score" 2>/dev/null || echo "0")
    
    if (( oom_score > 100 )); then
        oom_score=100
    fi
    
    echo "$oom_score"
}

################################################################################
# Function: Collect all monitoring data and write to CSV
################################################################################
collect_and_log_metrics() {
    # Check if process still exists
    if ! kill -0 "$TARGET_PID" 2>/dev/null; then
        echo "[ERROR] Process with PID $TARGET_PID not found or not running"
        return 1
    fi
    
    # Create or rotate CSV as needed
    create_or_rotate_csv || return 1
    
    # Collect metrics
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    local cpu_usage=$(get_cpu_usage)
    local memory_info=$(get_memory_info)
    local rss_kb=$(echo "$memory_info" | awk '{print $1}')
    local vsz_kb=$(echo "$memory_info" | awk '{print $2}')
    local mem_percent=$(echo "$memory_info" | awk '{print $3}')
    local rss_mb=$(echo "scale=2; ${rss_kb:-0} / 1024" | bc 2>/dev/null || echo "0")
    local vsz_mb=$(echo "scale=2; ${vsz_kb:-0} / 1024" | bc 2>/dev/null || echo "0")
    
    local thread_count=$(get_thread_count)
    local fd_count=$(get_fd_count)
    
    local heap_info=$(get_java_heap_info)
    local heap_max_mb=$(echo "$heap_info" | awk '{print $1}')
    local heap_used_mb=$(echo "$heap_info" | awk '{print $2}')
    
    local heap_percent=0
    if (( $(echo "${heap_max_mb:-0} > 0" | bc -l 2>/dev/null || echo "0") )); then
        heap_percent=$(echo "scale=2; ${heap_used_mb:-0} / ${heap_max_mb:-1} * 100" | bc 2>/dev/null || echo "0")
    fi
    
    local process_status=$(get_process_status)
    local oom_score=$(calculate_oom_likelihood "$mem_percent" "$heap_percent")
    
    # Append data to CSV
    if echo "$timestamp,$TARGET_PID,$cpu_usage,$rss_mb,$vsz_mb,$mem_percent,$thread_count,$fd_count,$heap_max_mb,$heap_used_mb,$heap_percent,$process_status,$oom_score" >> "$CURRENT_CSV_FILE"; then
        # Log to console
        echo "[$(date '+%Y-%m-%d %H:%M:%S')] PID: $TARGET_PID | CPU: ${cpu_usage}% | RSS: ${rss_mb}MB | MEM%: ${mem_percent}% | THREADS: $thread_count | OOM_SCORE: $oom_score"
        return 0
    else
        echo "[ERROR] Failed to write metrics to CSV"
        return 1
    fi
}

################################################################################
# Function: Purge old CSV files
################################################################################
purge_old_csv_files() {
    if [[ ! -d "$OUTPUT_FOLDER" ]]; then
        return 0
    fi
    
    local purge_timestamp=$(date -d "$PURGE_DAYS days ago" +%s 2>/dev/null || date -v-${PURGE_DAYS}d +%s 2>/dev/null || echo "0")
    
    if [[ "$purge_timestamp" == "0" ]]; then
        return 0
    fi
    
    # Find and delete files older than PURGE_DAYS
    find "$OUTPUT_FOLDER" -name "java_monitor_${TARGET_PID}_*.csv" -type f 2>/dev/null | while read -r file; do
        local file_timestamp=$(stat -c %Y "$file" 2>/dev/null || stat -f %m "$file" 2>/dev/null || echo "0")
        
        if [[ "$file_timestamp" != "0" ]] && [[ $file_timestamp -lt $purge_timestamp ]]; then
            rm -f "$file" 2>/dev/null
            echo "[INFO] Purged old CSV file: $file"
        fi
    done
    
    return 0
}

################################################################################
# Function: Cleanup signal handlers
################################################################################
cleanup() {
    echo ""
    echo "[INFO] Shutting down Java process monitor..."
    echo "[INFO] Final CSV file: $CURRENT_CSV_FILE"
    exit 0
}

################################################################################
# Function: Main monitoring loop
################################################################################
main_loop() {
    echo "[INFO] Starting Java process monitor"
    echo "[INFO] Target PID: $TARGET_PID"
    echo "[INFO] Interval: ${INTERVAL}s"
    echo "[INFO] CSV Rotation: Every ${ROTATE_HOURS}h"
    echo "[INFO] Auto Purge: Files older than ${PURGE_DAYS}d"
    echo "[INFO] Output Folder: $OUTPUT_FOLDER"
    echo ""
    
    local purge_counter=0
    local purge_check_interval=$((3600 / INTERVAL))  # Check every hour
    
    trap cleanup SIGINT SIGTERM
    
    while true; do
        if collect_and_log_metrics; then
            # Increment purge counter
            ((purge_counter++)) || true
            
            # Check for purging every hour
            if [[ $purge_counter -ge $purge_check_interval ]]; then
                purge_old_csv_files
                purge_counter=0
            fi
        else
            echo "[WARNING] Failed to collect metrics. Retrying in 10 seconds..."
            sleep 10
            continue
        fi
        
        sleep "$INTERVAL"
    done
}

################################################################################
# Main Entry Point
################################################################################
main() {
    parse_arguments "$@" || exit 1
    init_output_folder || exit 1
    main_loop
}

# Run main function
main "$@"
