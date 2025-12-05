#!/bin/bash
#
# 3つのSRUサイズ（64KB, 512KB, 1024KB）すべてで
# サーバー台数を2～1024台まで変化させてIncastシミュレーションを実行
# 【マルチコア対応版 - Bashのバックグラウンドジョブを使用】
#
# 特徴:
# - 3つのSRUサイズすべてを自動実行
# - サーバー1024台の接続数推移CSV・グラフを自動生成
# - マルチコア並列実行（追加ソフト不要）
# - 複数seed値での平均値算出に対応
#
# 繰り返し回数の設定:
#   スクリプト内の REPEAT 変数を変更してください
#   REPEAT=1  → seed=0 のみ（1回実行）
#   REPEAT=10 → seed=0~9 の10回分の平均
#   REPEAT=5  → seed=0~4 の5回分の平均
#

NOW=$(date '+%Y%m%d_%H%M%S')
RESULT_DIR="all_sru_server_sweep_${NOW}"

# サーバー台数のリスト
#SERVER_COUNTS=("2 4 8 16 32 64 96 128 160 192 224 256 320 384 512 640 768 896 1024")
SERVER_COUNTS=("2")
# 共通パラメータ（固定設定）
ADV_WIN="44"
LINK_BUF="40"
RTOMIN="0.2"
E_BUFMAX="40"
E_HOPMAX="1"
E_BW="1"
INIT_CONN="1024"
MAX_CONN="1024"

# 繰り返し回数（seed=0からrepeat-1まで実行して平均を取る）
# この値を変更することで、複数回の平均を取ることができます
# 例: REPEAT=10 なら seed=0~9 の10回分の平均を計算
REPEAT=1

# 並列実行数（固定: 12コア）
PARALLEL_JOBS=5

# SRUサイズのリスト（64KB, 512KB, 1024KB）
SRU_SIZES="1024"

echo "======================================"
echo "All SRU Server Count Sweep Simulation"
echo "【3つのSRUサイズ × マルチコア対応】"
echo "======================================"
echo "Date: ${NOW}"
echo "SRU Sizes: 1024KB"
echo "Common Parameters: ADV_WIN=${ADV_WIN}, LINK_BUF=${LINK_BUF}"
echo "Server counts: ${SERVER_COUNTS}"
echo "Repeat count: ${REPEAT} (seed 0-$((REPEAT-1))の平均)"
echo "Parallel jobs: ${PARALLEL_JOBS}"
echo "Results will be saved to: ${RESULT_DIR}"
echo "Method: Bashバックグラウンドジョブ（追加ソフト不要）"
echo ""
echo "【自動生成される内容】"
echo "  - 各SRU・各サーバー台数のシミュレーション結果"
echo "  - サーバー1024台の接続数推移CSV・グラフ（全SRU）"
echo "  - 総合サマリー（all_summary.txt/csv）"
echo "======================================"
echo ""

# 結果ディレクトリ作成
mkdir -p "${RESULT_DIR}"

# 総合サマリーファイル作成
ALL_SUMMARY_FILE="${RESULT_DIR}/all_summary.txt"
echo "# All SRU Server Count Sweep Results" > "${ALL_SUMMARY_FILE}"
echo "# Date: ${NOW}" >> "${ALL_SUMMARY_FILE}"
echo "# SRU Sizes: 64KB, 512KB, 1024KB" >> "${ALL_SUMMARY_FILE}"
echo "# Common Parameters: ADV_WIN=${ADV_WIN}, LINK_BUF=${LINK_BUF}" >> "${ALL_SUMMARY_FILE}"
echo "# Repeat count: ${REPEAT} (seed 0-$((REPEAT-1))の平均)" >> "${ALL_SUMMARY_FILE}"
echo "# Parallel jobs: ${PARALLEL_JOBS}" >> "${ALL_SUMMARY_FILE}"
echo "" >> "${ALL_SUMMARY_FILE}"

# 各SRUサイズで実行
for SRU_SIZE in ${SRU_SIZES}
do
    echo ""
    echo "======================================"
    echo "SRU=${SRU_SIZE}KB のシミュレーション開始"
    echo "======================================"
    
    # 使用するスクリプト（現在のディレクトリの共通ファイルを使用）
    SCRIPT="ahtcp.B.tcl"
    GP_CMD="gp.sh"
    
    # SRU用のディレクトリ作成
    SRU_DIR="${RESULT_DIR}/sru${SRU_SIZE}"
    mkdir -p "${SRU_DIR}"
    
    # サマリーファイル作成
    SUMMARY_FILE="${SRU_DIR}/summary.txt"
    echo "# SRU=${SRU_SIZE}KB Server Count Sweep Results" > "${SUMMARY_FILE}"
    echo "# Date: ${NOW}" >> "${SUMMARY_FILE}"
    echo "# Parameters: SRU=${SRU_SIZE}KB, ADV_WIN=${ADV_WIN}, LINK_BUF=${LINK_BUF}" >> "${SUMMARY_FILE}"
    echo "# MAX_CONN=${MAX_CONN}, INIT_CONN=${INIT_CONN}" >> "${SUMMARY_FILE}"
    echo "# Repeat count: ${REPEAT} (seed 0-$((REPEAT-1))の平均)" >> "${SUMMARY_FILE}"
    echo "" >> "${SUMMARY_FILE}"
    printf "%-10s %-15s %-12s %-15s %-10s\n" "Servers" "Goodput(Mbps)" "DropRate" "PacketsSent" "MaxQueue" >> "${SUMMARY_FILE}"
    printf "%-10s %-15s %-12s %-15s %-10s\n" "----------" "---------------" "------------" "---------------" "----------" >> "${SUMMARY_FILE}"

    # シミュレーション実行関数
    run_simulation() {
        local SVR=$1
        
        echo "[$(date '+%H:%M:%S')] SRU=${SRU_SIZE}KB: Starting ${SVR} servers (${REPEAT} runs)..."
        
        # 作業開始時のディレクトリを保存
        local WORK_DIR=$(pwd)
        
        # 各サーバー台数用のディレクトリ作成
        SVR_DIR="${SRU_DIR}/svr${SVR}"
        mkdir -p "${SVR_DIR}"
        
        # サーバー数に応じてINIT_CONNとMAX_CONNを調整
        # 全サーバーを一斉に起動（接続制御を無効化）
        local ACTUAL_INIT_CONN=${SVR}
        local ACTUAL_MAX_CONN=${SVR}
        
        # 平均値を格納する変数
        local TOTAL_GOODPUT=0
        local TOTAL_PACKETS_SENT=0
        local TOTAL_PACKETS_DROP=0
        local TOTAL_MAX_QUEUE=0
        local SUCCESS_COUNT=0
        
        # REPEAT回のシミュレーションを実行
        for SEED in $(seq 0 $((REPEAT-1)))
        do
            # seed毎のサブディレクトリ作成
            SEED_DIR="${SVR_DIR}/seed${SEED}"
            mkdir -p "${SEED_DIR}"
            
            # シミュレーション実行
            cd "${SEED_DIR}"
            
            ns "${WORK_DIR}/${SCRIPT}" ${SVR} ${ADV_WIN} ${SRU_SIZE} ${LINK_BUF} ${RTOMIN} ${E_BUFMAX} ${E_HOPMAX} ${E_BW} ${SEED} ${ACTUAL_INIT_CONN} ${ACTUAL_MAX_CONN} > simulation.log 2>&1
            
            if [ $? -eq 0 ]; then
                # Goodput計算
                if [ -f "out.ns" ]; then
                    ${WORK_DIR}/${GP_CMD} out.ns ${SVR} ${SRU_SIZE} > gp.dat
                    
                    # 結果を読み込み
                    if [ -f "gp.dat" ]; then
                        GOODPUT=$(awk '{print $1}' gp.dat | sed 's/[^0-9.]//g' | head -1)
                        PACKETS_SENT=$(awk '{print $2}' gp.dat | sed 's/[^0-9.]//g' | head -1)
                        PACKETS_DROP=$(awk '{print $3}' gp.dat | sed 's/[^0-9.]//g' | head -1)
                        
                        # 値が取得できなかった場合は0に設定
                        [[ -z "$GOODPUT" || "$GOODPUT" == "." || "$GOODPUT" == ".." ]] && GOODPUT="0"
                        [[ -z "$PACKETS_SENT" || "$PACKETS_SENT" == "." || "$PACKETS_SENT" == ".." ]] && PACKETS_SENT="0"
                        [[ -z "$PACKETS_DROP" || "$PACKETS_DROP" == "." || "$PACKETS_DROP" == ".." ]] && PACKETS_DROP="0"
                        
                        # 最大キュー長
                        if [ -f "out.q" ]; then
                            MAX_QUEUE=$(grep -v '^0' out.q | sort -nr -k 2 | head -1 | awk '{print $2}' | sed 's/[^0-9.]//g')
                            [[ -z "${MAX_QUEUE}" || "${MAX_QUEUE}" == "." || "${MAX_QUEUE}" == ".." ]] && MAX_QUEUE="0"
                        else
                            MAX_QUEUE="0"
                        fi
                        
                        # 再度、空の値や不正な値を0に置き換え（二重チェック）
                        [[ -z "$GOODPUT" || "$GOODPUT" == "." || "$GOODPUT" == ".." ]] && GOODPUT="0"
                        [[ -z "$PACKETS_SENT" || "$PACKETS_SENT" == "." || "$PACKETS_SENT" == ".." ]] && PACKETS_SENT="0"
                        [[ -z "$PACKETS_DROP" || "$PACKETS_DROP" == "." || "$PACKETS_DROP" == ".." ]] && PACKETS_DROP="0"
                        [[ -z "$MAX_QUEUE" || "$MAX_QUEUE" == "." || "$MAX_QUEUE" == ".." ]] && MAX_QUEUE="0"
                        
                        # 合計に追加（bcのエラーを防ぐため、値の検証を追加）
                        if [[ "$GOODPUT" =~ ^[0-9]+\.?[0-9]*$ ]]; then
                            TOTAL_GOODPUT=$(echo "${TOTAL_GOODPUT} + ${GOODPUT}" | bc 2>/dev/null || echo "${TOTAL_GOODPUT}")
                        fi
                        if [[ "$PACKETS_SENT" =~ ^[0-9]+\.?[0-9]*$ ]]; then
                            TOTAL_PACKETS_SENT=$(echo "${TOTAL_PACKETS_SENT} + ${PACKETS_SENT}" | bc 2>/dev/null || echo "${TOTAL_PACKETS_SENT}")
                        fi
                        if [[ "$PACKETS_DROP" =~ ^[0-9]+\.?[0-9]*$ ]]; then
                            TOTAL_PACKETS_DROP=$(echo "${TOTAL_PACKETS_DROP} + ${PACKETS_DROP}" | bc 2>/dev/null || echo "${TOTAL_PACKETS_DROP}")
                        fi
                        if [[ "$MAX_QUEUE" =~ ^[0-9]+\.?[0-9]*$ ]]; then
                            TOTAL_MAX_QUEUE=$(echo "${TOTAL_MAX_QUEUE} + ${MAX_QUEUE}" | bc 2>/dev/null || echo "${TOTAL_MAX_QUEUE}")
                        fi
                        SUCCESS_COUNT=$((SUCCESS_COUNT + 1))
                        
                        echo "[$(date '+%H:%M:%S')] SRU=${SRU_SIZE}KB: ${SVR} servers, seed=${SEED} (Goodput: ${GOODPUT} Mbps)"
                    fi
                fi
            else
                echo "[$(date '+%H:%M:%S')] SRU=${SRU_SIZE}KB: ERROR for ${SVR} servers, seed=${SEED}"
            fi
            
            cd "${WORK_DIR}"
        done
        
        # 平均値を計算
        if [ ${SUCCESS_COUNT} -gt 0 ]; then
            # 値が空や不正な場合は0に設定
            [[ -z "$TOTAL_GOODPUT" || ! "$TOTAL_GOODPUT" =~ ^[0-9.]+$ ]] && TOTAL_GOODPUT="0"
            [[ -z "$TOTAL_PACKETS_SENT" || ! "$TOTAL_PACKETS_SENT" =~ ^[0-9.]+$ ]] && TOTAL_PACKETS_SENT="0"
            [[ -z "$TOTAL_PACKETS_DROP" || ! "$TOTAL_PACKETS_DROP" =~ ^[0-9.]+$ ]] && TOTAL_PACKETS_DROP="0"
            [[ -z "$TOTAL_MAX_QUEUE" || ! "$TOTAL_MAX_QUEUE" =~ ^[0-9.]+$ ]] && TOTAL_MAX_QUEUE="0"
            
            AVG_GOODPUT=$(echo "scale=6; ${TOTAL_GOODPUT} / ${SUCCESS_COUNT}" | bc 2>/dev/null || echo "0")
            AVG_PACKETS_SENT=$(echo "scale=0; ${TOTAL_PACKETS_SENT} / ${SUCCESS_COUNT}" | bc 2>/dev/null || echo "0")
            AVG_PACKETS_DROP=$(echo "scale=0; ${TOTAL_PACKETS_DROP} / ${SUCCESS_COUNT}" | bc 2>/dev/null || echo "0")
            AVG_MAX_QUEUE=$(echo "scale=2; ${TOTAL_MAX_QUEUE} / ${SUCCESS_COUNT}" | bc 2>/dev/null || echo "0")
            
            # Drop Rate計算
            if [ "${AVG_PACKETS_SENT}" != "0" ] && [[ "$AVG_PACKETS_SENT" =~ ^[0-9.]+$ ]] && [[ "$AVG_PACKETS_DROP" =~ ^[0-9.]+$ ]]; then
                AVG_DROP_RATE=$(echo "scale=6; ${AVG_PACKETS_DROP} / ${AVG_PACKETS_SENT}" | bc 2>/dev/null || echo "0")
            else
                AVG_DROP_RATE="0"
            fi
            
            # 平均結果を出力
            echo "${SVR} ${AVG_GOODPUT} ${AVG_DROP_RATE} ${AVG_PACKETS_SENT} ${AVG_MAX_QUEUE}" > "${SVR_DIR}/result.txt"
            
            echo "[$(date '+%H:%M:%S')] SRU=${SRU_SIZE}KB: Completed ${SVR} servers (${SUCCESS_COUNT}/${REPEAT} runs, Avg Goodput: ${AVG_GOODPUT} Mbps)"
        else
            echo "[$(date '+%H:%M:%S')] SRU=${SRU_SIZE}KB: All runs FAILED for ${SVR} servers"
            echo "${SVR} ERROR ERROR ERROR ERROR" > "${SVR_DIR}/result.txt"
        fi
    }

    
    # 並列実行
    echo "並列実行開始（最大 ${PARALLEL_JOBS} ジョブ）..."
    echo ""
    
    running_jobs=0
    
    # 各サーバー台数でシミュレーション実行
    for SVR in ${SERVER_COUNTS}
    do
        # 並列実行数の上限に達したら待機
        while [ "${running_jobs}" -ge "${PARALLEL_JOBS}" ]
        do
            wait -n 2>/dev/null
            running_jobs=$((running_jobs - 1))
        done
        
        # バックグラウンドでシミュレーション実行
        run_simulation ${SVR} &
        running_jobs=$((running_jobs + 1))
    done
    
    # 残りのジョブの完了を待つ
    echo ""
    echo "全ジョブ起動完了。完了を待機中..."
    wait
    
    echo ""
    echo "======================================"
    echo "SRU=${SRU_SIZE}KB のシミュレーション完了！"
    echo "======================================"
    echo "結果を集計中..."
    
    # 結果をサマリーファイルに集約
    for SVR in ${SERVER_COUNTS}
    do
        if [ -f "${SRU_DIR}/svr${SVR}/result.txt" ]; then
            read S_NUM GOODPUT DROP_RATE PACKETS_SENT MAX_QUEUE < "${SRU_DIR}/svr${SVR}/result.txt"
            printf "%-10s %-15s %-12s %-15s %-10s\n" "${S_NUM}" "${GOODPUT}" "${DROP_RATE}" "${PACKETS_SENT}" "${MAX_QUEUE}" >> "${SUMMARY_FILE}"
        else
            printf "%-10s %-15s %-12s %-15s %-10s\n" "${SVR}" "MISSING" "MISSING" "MISSING" "MISSING" >> "${SUMMARY_FILE}"
        fi
    done
    
    echo ""
    echo "SRU=${SRU_SIZE}KB サマリー:"
    cat "${SUMMARY_FILE}"
    
    # CSV形式でも出力
    CSV_FILE="${SRU_DIR}/summary.csv"
    echo "servers,goodput_mbps,drop_rate,packets_sent,max_queue" > "${CSV_FILE}"
    tail -n +8 "${SUMMARY_FILE}" | grep -v "^-" | grep -v "^#" | awk '{print $1","$2","$3","$4","$5}' >> "${CSV_FILE}"
    echo "CSV file created: ${CSV_FILE}"
    
    # 総合サマリーに追記
    echo "" >> "${ALL_SUMMARY_FILE}"
    echo "========================================" >> "${ALL_SUMMARY_FILE}"
    echo "SRU=${SRU_SIZE}KB Results" >> "${ALL_SUMMARY_FILE}"
    echo "========================================" >> "${ALL_SUMMARY_FILE}"
    cat "${SUMMARY_FILE}" >> "${ALL_SUMMARY_FILE}"
    
done

echo ""
echo "======================================"
echo "全SRUサイズのシミュレーション完了！"
echo "======================================"
echo "結果ディレクトリ: ${RESULT_DIR}"
echo ""
echo "各SRUの結果:"
echo "  SRU=64KB   : ${RESULT_DIR}/sru64/summary.txt"
echo "  SRU=512KB  : ${RESULT_DIR}/sru512/summary.txt"
echo "  SRU=1024KB : ${RESULT_DIR}/sru1024/summary.txt"
echo ""
echo "総合サマリー: ${ALL_SUMMARY_FILE}"
echo ""
echo "======================================"

# 総合CSV作成
ALL_CSV="${RESULT_DIR}/all_summary.csv"
echo "sru_size,servers,goodput_mbps,drop_rate,packets_sent,max_queue" > "${ALL_CSV}"
for SRU_SIZE in ${SRU_SIZES}
do
    if [ -f "${RESULT_DIR}/sru${SRU_SIZE}/summary.csv" ]; then
        tail -n +2 "${RESULT_DIR}/sru${SRU_SIZE}/summary.csv" | awk -v sru=${SRU_SIZE} -F',' '{print sru","$0}' >> "${ALL_CSV}"
    fi
done
echo "総合CSV作成: ${ALL_CSV}"

echo ""
echo "======================================"
echo "サーバー1024台の接続数推移を分析中..."
echo "======================================"

# 各SRUでサーバー1024台の接続数推移を分析
for SRU_SIZE in ${SRU_SIZES}
do
    SVR_1024_DIR="${RESULT_DIR}/sru${SRU_SIZE}/svr1024"
    
    # 最後のseedのout.nsファイルを使用
    LAST_SEED=$((REPEAT-1))
    OUT_NS_FILE="${SVR_1024_DIR}/seed${LAST_SEED}/out.ns"
    
    if [ -f "${OUT_NS_FILE}" ]; then
        echo ""
        echo "SRU=${SRU_SIZE}KB, サーバー1024台の接続数推移を分析中 (seed=${LAST_SEED})..."
        
        # 接続数カウントCSV生成
        OUTPUT_CSV="${SVR_1024_DIR}/connection_count.csv"
        python3 count_connections_from_ns.py "${OUT_NS_FILE}" "${OUTPUT_CSV}"
        
        if [ -f "${OUTPUT_CSV}" ]; then
            echo "  ✓ CSV作成: ${OUTPUT_CSV}"
            
            # 統計情報を取得
            MAX_CONCURRENT=$(tail -n +2 "${OUTPUT_CSV}" | awk -F',' '{print $2}' | sort -n | tail -1)
            START_TIME=$(tail -n +2 "${OUTPUT_CSV}" | head -1 | awk -F',' '{print $1}')
            END_TIME=$(tail -n +2 "${OUTPUT_CSV}" | tail -1 | awk -F',' '{print $1}')
            DURATION=$(echo "${END_TIME} - ${START_TIME}" | bc)
            
            # Gnuplotスクリプト生成
            GNUPLOT_SCRIPT="${SVR_1024_DIR}/plot_connections.gnuplot"
            PNG_OUTPUT="${SVR_1024_DIR}/connection_count.png"
            
            cat > "${GNUPLOT_SCRIPT}" << GNUPLOT_EOF
#!/usr/bin/gnuplot

# 出力設定
set terminal pngcairo enhanced font 'Arial,12' size 1400,700
set output '${PNG_OUTPUT}'

# グラフタイトルと軸ラベル
set title "Active Connection Count Over Time (1024 Servers, SRU=${SRU_SIZE}KB)" font 'Arial,16' enhanced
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
set label 1 "Total Servers: 1024" at graph 0.02, graph 0.95 font 'Arial,11' front
set label 2 "SRU Size: ${SRU_SIZE} KB" at graph 0.02, graph 0.90 font 'Arial,11' front
set label 3 "Max Concurrent: ${MAX_CONCURRENT}" at graph 0.02, graph 0.85 font 'Arial,11' front
set label 4 "Start Time: ${START_TIME} s" at graph 0.02, graph 0.80 font 'Arial,11' front
set label 5 "End Time: ${END_TIME} s" at graph 0.02, graph 0.75 font 'Arial,11' front
set label 6 "Duration: ${DURATION} s" at graph 0.02, graph 0.70 font 'Arial,11' front

# プロット
plot '${OUTPUT_CSV}' using 1:2 with lines linewidth 2 linecolor rgb "#2563eb" title "Active Connections"
GNUPLOT_EOF
            
            # グラフ生成
            gnuplot "${GNUPLOT_SCRIPT}" 2>&1
            
            if [ -f "${PNG_OUTPUT}" ]; then
                echo "  ✓ グラフ作成: ${PNG_OUTPUT}"
            else
                echo "  ⚠ グラフ生成失敗"
            fi
        else
            echo "  ⚠ CSV生成失敗"
        fi
    else
        echo "  ⚠ SRU=${SRU_SIZE}KB: out.ns not found"
    fi
done

echo ""
echo "======================================"
echo "接続数推移の分析完了"
echo "======================================"
echo ""
echo "サーバー1024台の接続数推移ファイル:"
ls -lh "${RESULT_DIR}"/sru*/svr1024/connection_count.{csv,png} 2>/dev/null | awk '{print "  "$9" ("$5")"}'

echo ""
echo "======================================"
echo "全処理完了"
echo "======================================"

echo ""
echo "サマリー表示:"
cat "${ALL_SUMMARY_FILE}"
