#!/bin/bash

# ==============================================================================
# Java Memory Monitor Script
# 用途：定時紀錄 Java PID 的 RES (RSS) 記憶體與 jstat GC/Heap 狀態並輸出至 CSV
# ==============================================================================

# 檢查參數
if [ "$#" -lt 1 ]; then
    echo "使用方式: $0 <PID> [紀錄間隔秒數(預設5)] [輸出檔案(預設mem_monitor_<PID>.csv)]"
    echo "範例: $0 12345 5 output.csv"
    exit 1
fi

PID=$1
INTERVAL=${2:-5}
OUTPUT_FILE=${3:-"mem_monitor_${PID}.csv"}

# 檢查 PID 是否存在
if ! ps -p $PID > /dev/null 2>&1; then
    echo "錯誤: 找不到 PID 為 $PID 的程序！"
    exit 1
fi

# 檢查 jstat 是否可用
if ! command -v jstat &> /dev/null; then
    echo "警告: 未找到 jstat 命令，請確認 JDK bin 目錄已加入 PATH。"
    exit 1
fi

echo "開始監控 PID: $PID"
echo "採樣間隔: ${INTERVAL} 秒"
echo "輸出檔案: ${OUTPUT_FILE}"
echo "按 Ctrl+C 可隨時停止監控。"

# 寫入 CSV 標頭 (Header)
# Timestamp: 時間戳記
# RES_MB: Linux 系統層級抓到的 RES (RSS) 實體記憶體 (MB)
# EU/OU: Eden / Old 區目前使用量 (KB)
# EC/OC: Eden / Old 區最大容量 (KB)
# S0U/S1U: Survivor 區目前使用量 (KB)
# MC/MU: Metaspace 容量與使用量 (KB)
# YGC/FGC: Young / Full GC 累計次數
echo "Timestamp,PID,RES_MB,S0U_KB,S1U_KB,EU_KB,EC_KB,OU_KB,OC_KB,MU_KB,MC_KB,YGC,FGC" > "$OUTPUT_FILE"

# 捕捉 Ctrl+C 訊號優雅離開
trap 'echo -e "\n監控已停止。檔案已儲存至 ${OUTPUT_FILE}"; exit 0' SIGINT SIGTERM

while true; do
    # 1. 檢查 PID 是否還活著
    if ! ps -p $PID > /dev/null 2>&1; then
        echo "PID $PID 已終止，停止監控。"
        break
    fi

    TIMESTAMP=$(date "+%Y-%m-%d %H:%M:%S")

    # 2. 抓取 Linux RES (RSS) 實體記憶體 (單位: MB)
    # 使用 ps 指令取得 rss (KB)，再換算成 MB
    RSS_KB=$(ps -o rss= -p $PID 2>/dev/null | tr -d ' ')
    if [ -n "$RSS_KB" ]; then
        RES_MB=$(echo "scale=2; $RSS_KB / 1024" | bc 2>/dev/null || echo "$((RSS_KB / 1024))")
    else
        RES_MB="N/A"
    fi

    # 3. 抓取 jstat -gc 數據
    # jstat -gc 會輸出兩行 (第一行為標頭，第二行為數值)
    JSTAT_OUT=$(jstat -gc $PID 2>/dev/null | tail -n 1)

    if [ -n "$JSTAT_OUT" ]; then
        # 解析 jstat 輸出欄位
        # 欄位順序依據標準 JDK 8+: S0C S1C S0U S1U EC EU OC OU MC MU YGC YGCT FGC FGCT GCT
        S0U=$(echo $JSTAT_OUT | awk '{print $3}')
        S1U=$(echo $JSTAT_OUT | awk '{print $4}')
        EC=$(echo $JSTAT_OUT | awk '{print $5}')
        EU=$(echo $JSTAT_OUT | awk '{print $6}')
        OC=$(echo $JSTAT_OUT | awk '{print $7}')
        OU=$(echo $JSTAT_OUT | awk '{print $8}')
        MC=$(echo $JSTAT_OUT | awk '{print $9}')
        MU=$(echo $JSTAT_OUT | awk '{print $10}')
        YGC=$(echo $JSTAT_OUT | awk '{print $11}')
        FGC=$(echo $JSTAT_OUT | awk '{print $13}')

        # 寫入 CSV
        echo "${TIMESTAMP},${PID},${RES_MB},${S0U},${S1U},${EU},${EC},${OU},${OC},${MU},${MC},${YGC},${FGC}" >> "$OUTPUT_FILE"
    else
        echo "${TIMESTAMP},${PID},${RES_MB},N/A,N/A,N/A,N/A,N/A,N/A,N/A,N/A,N/A,N/A" >> "$OUTPUT_FILE"
    fi

    sleep $INTERVAL
done
