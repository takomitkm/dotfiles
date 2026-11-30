@echo off
cd /d ${SCHOOL_WORKDIR}\fdtd-bench
${SCHOOL_WORKDIR}\miniconda3\envs\lumerical-lab\python.exe bench_lumapi2.py > bench2-sched-out.txt 2>&1
echo END_MARK >> bench2-sched-out.txt
