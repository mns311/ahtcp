#!/bin/bash
#
# 全SRU・全サーバー数の全seedに対してCSVとグラフを生成し、
# 複数のグラフを1つの画像にまとめる
#

# ====================================
# 設定: ここでディレクトリを指定
# ====================================
RESULT_BASE_DIR="all_sru_server_sweep_20251106_220121"

# ====================================

WORK_DIR=$(pwd)

if [ ! -d "${RESULT_BASE_DIR}" ]; then
    echo "Error: Directory ${RESULT_BASE_DIR} not found"
    echo "Please edit the script to set the correct RESULT_BASE_DIR"
    exit 1
fi

echo "======================================"
echo "全SRU・全サーバー数・全Seedの接続数推移を分析"
echo "======================================"
echo "Base Directory: ${RESULT_BASE_DIR}"
echo ""

# 関数定義
process_server_directory() {
    local SVR_DIR="$1"
    local SRU_SIZE="$2"
    local SVR_COUNT="$3"
    
    # 各seedディレクトリを処理
    SEED_DIRS=($(ls -d ${SVR_DIR}/seed* 2>/dev/null | sort -V))
    NUM_SEEDS=${#SEED_DIRS[@]}
    
    if [ ${NUM_SEEDS} -eq 0 ]; then
        echo "  No seed directories found, skipping..."
        return
    fi
    
    echo "  Found ${NUM_SEEDS} seed directories"
    echo ""
    
    # 各seedのCSVを生成
    for SEED_DIR in "${SEED_DIRS[@]}"
    do
        SEED_NAME=$(basename "${SEED_DIR}")
        OUT_NS="${SEED_DIR}/out.ns"
        
        if [ -f "${OUT_NS}" ]; then
            echo "  Processing ${SEED_NAME}..."
            OUTPUT_CSV="${SEED_DIR}/connection_count.csv"
            
            python3 "${WORK_DIR}/count_connections_from_ns.py" "${OUT_NS}" "${OUTPUT_CSV}" 2>/dev/null
            
            if [ -f "${OUTPUT_CSV}" ]; then
                echo "    ✓ CSV created"
            else
                echo "    ✗ CSV creation failed"
            fi
        else
            echo "    ✗ ${SEED_NAME}: out.ns not found"
        fi
    done
    
    echo ""
    echo "  Generating combined graph..."
    
    # Gnuplotスクリプトを生成（マルチプロット）
    COMBINED_SCRIPT="${SVR_DIR}/plot_all_seeds_combined.gnuplot"
    COMBINED_PNG="${SVR_DIR}/all_seeds_combined.png"
    
    # グリッドレイアウトを計算
    if [ ${NUM_SEEDS} -le 4 ]; then
        COLS=2
        ROWS=$(( (NUM_SEEDS + 1) / 2 ))
    elif [ ${NUM_SEEDS} -le 9 ]; then
        COLS=3
        ROWS=$(( (NUM_SEEDS + 2) / 3 ))
    else
        COLS=4
        ROWS=$(( (NUM_SEEDS + 3) / 4 ))
    fi
    
    # 画像サイズを調整
    IMG_WIDTH=$((COLS * 450))
    IMG_HEIGHT=$((ROWS * 350))
    
    cat > "${COMBINED_SCRIPT}" << 'GNUPLOT_HEADER'
#!/usr/bin/gnuplot

# マルチプロット設定
GNUPLOT_HEADER
    
    echo "set terminal pngcairo enhanced font 'Arial,10' size ${IMG_WIDTH},${IMG_HEIGHT}" >> "${COMBINED_SCRIPT}"
    echo "set output '${COMBINED_PNG}'" >> "${COMBINED_SCRIPT}"
    echo "" >> "${COMBINED_SCRIPT}"
    echo "set multiplot layout ${ROWS},${COLS} title 'Active Connections Over Time (${SVR_COUNT} Servers, SRU=${SRU_SIZE}KB - All Seeds)' font 'Arial,14'" >> "${COMBINED_SCRIPT}"
    echo "" >> "${COMBINED_SCRIPT}"
    echo "# データファイル設定" >> "${COMBINED_SCRIPT}"
    echo "set datafile separator \",\"" >> "${COMBINED_SCRIPT}"
    echo "" >> "${COMBINED_SCRIPT}"
    echo "# 共通設定" >> "${COMBINED_SCRIPT}"
    echo "set grid linewidth 0.5 linecolor rgb \"#d0d0d0\"" >> "${COMBINED_SCRIPT}"
    echo "set xlabel 'Time (s)' font 'Arial,9'" >> "${COMBINED_SCRIPT}"
    echo "set ylabel 'Connections' font 'Arial,9'" >> "${COMBINED_SCRIPT}"
    echo "set key off" >> "${COMBINED_SCRIPT}"
    echo "" >> "${COMBINED_SCRIPT}"
    
    # 各seedのプロットを追加
    SEED_NUM=0
    for SEED_DIR in "${SEED_DIRS[@]}"
    do
        SEED_NAME=$(basename "${SEED_DIR}")
        CSV_FILE="${SEED_DIR}/connection_count.csv"
        
        if [ -f "${CSV_FILE}" ]; then
            # 統計情報を取得
            MAX_CONN=$(tail -n +2 "${CSV_FILE}" | awk -F',' '{print $2}' | sort -n | tail -1)
            START_TIME=$(tail -n +2 "${CSV_FILE}" | head -1 | awk -F',' '{print $1}')
            END_TIME=$(tail -n +2 "${CSV_FILE}" | tail -1 | awk -F',' '{print $1}')
            
            if [ -z "${MAX_CONN}" ]; then
                MAX_CONN="0"
            fi
            
            echo "# ${SEED_NAME}" >> "${COMBINED_SCRIPT}"
            echo "set title '${SEED_NAME} (Max: ${MAX_CONN})' font 'Arial,10'" >> "${COMBINED_SCRIPT}"
            echo "plot '${CSV_FILE}' using 1:2 with lines linewidth 1.5 linecolor rgb \"#2563eb\"" >> "${COMBINED_SCRIPT}"
            echo "" >> "${COMBINED_SCRIPT}"
            
            SEED_NUM=$((SEED_NUM + 1))
        fi
    done
    
    echo "unset multiplot" >> "${COMBINED_SCRIPT}"
    
    # グラフ生成
    gnuplot "${COMBINED_SCRIPT}" 2>&1 > /dev/null
    
    if [ -f "${COMBINED_PNG}" ]; then
        FILE_SIZE=$(du -h "${COMBINED_PNG}" | awk '{print $1}')
        echo "  ✓ Combined graph created: ${COMBINED_PNG} (${FILE_SIZE})"
    else
        echo "  ✗ Graph generation failed"
    fi
    
    echo ""
    echo "  Generating individual graphs..."
    
    # 各seedの個別グラフも生成
    for SEED_DIR in "${SEED_DIRS[@]}"
    do
        SEED_NAME=$(basename "${SEED_DIR}")
        CSV_FILE="${SEED_DIR}/connection_count.csv"
        
        if [ -f "${CSV_FILE}" ]; then
            PNG_FILE="${SEED_DIR}/connection_count.png"
            GNUPLOT_SCRIPT="${SEED_DIR}/plot_connections.gnuplot"
            
            # 統計情報を取得
            MAX_CONN=$(tail -n +2 "${CSV_FILE}" | awk -F',' '{print $2}' | sort -n | tail -1)
            START_TIME=$(tail -n +2 "${CSV_FILE}" | head -1 | awk -F',' '{print $1}')
            END_TIME=$(tail -n +2 "${CSV_FILE}" | tail -1 | awk -F',' '{print $1}')
            DURATION=$(echo "${END_TIME} - ${START_TIME}" | bc)
            
            if [ -z "${MAX_CONN}" ]; then
                MAX_CONN="0"
            fi
            
            # Gnuplotスクリプト生成
            cat > "${GNUPLOT_SCRIPT}" << GNUPLOT_EOF
#!/usr/bin/gnuplot

# 出力設定
set terminal pngcairo enhanced font 'Arial,12' size 1200,600
set output '${PNG_FILE}'

# グラフタイトルと軸ラベル
set title "Active Connection Count Over Time\\n${SVR_COUNT} Servers, SRU=${SRU_SIZE}KB, ${SEED_NAME}" font 'Arial,14' enhanced
set xlabel "Time (seconds)" font 'Arial,12'
set ylabel "Active Connections" font 'Arial,12'

# グリッド設定
set grid linewidth 1 linecolor rgb "#d0d0d0"

# データファイル設定（CSVヘッダーをスキップ）
set datafile separator ","

# 凡例の位置
set key right top

# マージンの設定
set lmargin 10
set rmargin 15
set tmargin 3
set bmargin 4

# 統計情報をラベルとして追加
set label 1 "Total Servers: ${SVR_COUNT}" at graph 0.02, graph 0.95 font 'Arial,11' front
set label 2 "SRU Size: ${SRU_SIZE} KB" at graph 0.02, graph 0.90 font 'Arial,11' front
set label 3 "Max Concurrent: ${MAX_CONN}" at graph 0.02, graph 0.85 font 'Arial,11' front
set label 4 "Start Time: ${START_TIME} s" at graph 0.02, graph 0.80 font 'Arial,11' front
set label 5 "End Time: ${END_TIME} s" at graph 0.02, graph 0.75 font 'Arial,11' front
set label 6 "Duration: ${DURATION} s" at graph 0.02, graph 0.70 font 'Arial,11' front

# プロット
plot '${CSV_FILE}' using 1:2 with lines linewidth 2 linecolor rgb "#2563eb" title "Active Connections"
GNUPLOT_EOF
            
            gnuplot "${GNUPLOT_SCRIPT}" 2>&1 > /dev/null
            
            if [ -f "${PNG_FILE}" ]; then
                echo "    ✓ ${SEED_NAME}"
            fi
        fi
    done
    
    echo "  Completed ${SVR_NAME}"
}

# SRUディレクトリを検出
SRU_DIRS=($(ls -d ${RESULT_BASE_DIR}/sru* 2>/dev/null | sort -V))

if [ ${#SRU_DIRS[@]} -eq 0 ]; then
    echo "Error: No SRU directories found in ${RESULT_BASE_DIR}"
    exit 1
fi

echo "Found ${#SRU_DIRS[@]} SRU directories:"
for SRU_DIR in "${SRU_DIRS[@]}"; do
    echo "  - $(basename ${SRU_DIR})"
done
echo ""

# 各SRUディレクトリを処理
for SRU_DIR in "${SRU_DIRS[@]}"; do
    SRU_NAME=$(basename "${SRU_DIR}")
    # SRUサイズを抽出（例: sru64 -> 64）
    SRU_SIZE=$(echo "${SRU_NAME}" | sed 's/sru//')
    
    echo "======================================"
    echo "Processing ${SRU_NAME} (SRU=${SRU_SIZE}KB)"
    echo "======================================"
    echo ""
    
    # サーバー数ディレクトリを検出
    SVR_DIRS=($(ls -d ${SRU_DIR}/svr* 2>/dev/null | sort -V))
    
    if [ ${#SVR_DIRS[@]} -eq 0 ]; then
        echo "Warning: No server directories found in ${SRU_DIR}"
        continue
    fi
    
    echo "Found ${#SVR_DIRS[@]} server count directories"
    echo ""
    
    # 各サーバー数ディレクトリを処理
    for SVR_DIR in "${SVR_DIRS[@]}"; do
        SVR_NAME=$(basename "${SVR_DIR}")
        # サーバー数を抽出（例: svr1024 -> 1024）
        SVR_COUNT=$(echo "${SVR_NAME}" | sed 's/svr//')
        
        echo "--------------------------------------"
        echo "${SRU_NAME} / ${SVR_NAME} (${SVR_COUNT} servers)"
        echo "--------------------------------------"
        
        process_server_directory "${SVR_DIR}" "${SRU_SIZE}" "${SVR_COUNT}"
        
        echo ""
    done
    
    echo "======================================"
    echo "Completed ${SRU_NAME}"
    echo "======================================"
    echo ""
done

echo ""
echo "======================================"
echo "全処理完了"
echo "======================================"
echo ""
echo "生成されたファイル:"
echo "  統合グラフ: ${RESULT_BASE_DIR}/sru*/svr*/all_seeds_combined.png"
echo "  個別CSV: ${RESULT_BASE_DIR}/sru*/svr*/seed*/connection_count.csv"
echo "  個別グラフ: ${RESULT_BASE_DIR}/sru*/svr*/seed*/connection_count.png"
echo ""
