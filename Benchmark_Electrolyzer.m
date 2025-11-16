 %%
% 1. 模块化
% 2. 结构体
% 3. 功能封装为子函数
clc;
clear;
%% data:  data, model
global data model;

%% read data
filename = 'testdata_33bus.xlsx';
read_IEEE33();%读取网络参数
h_filename = 'testdata_33bus.xlsx';
read_heat51(h_filename);

%% initializing
Initialize_Electrolyzer();

%% define variables
% 建模
model = []; model.st = []; model.objective = [];
DistFlow_Electrolyzer();
Heat_Net_Electrolyzer();
Electrolyzer_H2();

%% define obj
define_objective_Electrolyzer();

%% Pareto分析
fprintf('\n=== 开始Pareto前沿分析 ===\n');
Pareto_eps(8);  % 8个Pareto点（减少数量以提高成功率）

%% 生成调度结果图
fprintf('\n=== 生成调度结果图 ===\n');
plot_scheduling_results();

fprintf('\n=== 程序运行完成 ===\n');