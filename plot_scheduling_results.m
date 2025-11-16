function plot_scheduling_results()
global data model

fprintf('生成调度结果图...\n');

% 检查是否有求解结果
if ~isfield(model, 'sol') || isempty(model.sol) || model.sol.problem ~= 0
    fprintf('没有有效的求解结果，使用最小成本解作为示例\n');
    % 使用最小成本解
    model.sol = optimize(model.st, model.obj1, model.ops);
end

if model.sol.problem == 0
    % 提取关键变量值
    extract_and_plot_scheduling();
else
    fprintf('求解失败，无法生成调度图\n');
end
end

function extract_and_plot_scheduling()
global data model

%% 创建综合调度图
create_comprehensive_scheduling_plot();

%% 创建子系统详细图
create_subsystem_detailed_plots();

%% 创建Pareto前沿图（如果有）
if isfield(model, 'Pareto') && ~isempty(model.Pareto)
    create_pareto_plot();
end

fprintf('调度结果图生成完成\n');
end

function create_comprehensive_scheduling_plot()
global data model

Horizon = data.Horizon;
time_hours = 1:Horizon;

% 提取数据
P_buy = value(model.judge.Pbuy) * 10000;
P_wt_total = sum(value(model.p_wt), 1) * 10000;
P_CHP_total = sum(value(model.judge.P_CHP), 1) * 10000;
P_elz_total = sum(value(model.h2.P_elz), 1) * 10000;
P_load_total = sum(data.mpc.Pload, 1) * 10000;

H_CHP_total = sum(value(model.judge.H_CHP), 1);
H_GB_total = value(model.judge.H_GB);
H_rec_total = sum(value(model.h2.H_rec), 1);
if isfield(model.h2, 'H2B_heat')
    H2B_heat_total = value(model.h2.H2B_heat);
else
    H2B_heat_total = zeros(1, Horizon);
end

if isfield(model, 'heat_judge') && isfield(model.heat_judge, 'pd')
    H_load_total = sum(value(model.heat_judge.pd), 2)';
else
    H_load_total = zeros(1, Horizon);
end

% 创建综合图
figure('Position', [100, 100, 1400, 1000]);

% 1. 电力平衡 - 使用MATLAB内置area函数
subplot(3, 2, 1);
area_data = [P_wt_total; P_CHP_total; P_buy; -P_elz_total]';
h_area = area(time_hours, area_data, 'LineStyle', 'none');
hold on;
plot(time_hours, P_load_total, 'k-', 'LineWidth', 2, 'DisplayName', '总电负荷');
title('电力平衡 (kW)');
xlabel('时间 (h)');
ylabel('功率 (kW)');
legend('风电', 'CHP', '购电', '电解槽', '总负荷', 'Location', 'best');
grid on;

% 2. 热力平衡 - 使用MATLAB内置area函数
subplot(3, 2, 2);
area_data = [H_CHP_total; H_GB_total; H_rec_total; H2B_heat_total]';
h_area = area(time_hours, area_data, 'LineStyle', 'none');
hold on;
plot(time_hours, H_load_total, 'k-', 'LineWidth', 2, 'DisplayName', '总热负荷');
title('热力平衡 (kW)');
xlabel('时间 (h)');
ylabel('功率 (kW)');
legend('CHP产热', '燃气锅炉', '电解余热', '氢锅炉', '总热负荷', 'Location', 'best');
grid on;

% 3. 储能状态
subplot(3, 2, 3);
SOC_BT = value(model.judge.SOC);
plot(time_hours, SOC_BT(1,1:Horizon)*100, 'b-', 'LineWidth', 2, 'DisplayName', '电池储能SOC');
hold on;
W_HS = value(model.judge.W_HS);
plot(time_hours, W_HS(1,1:Horizon), 'r-', 'LineWidth', 2, 'DisplayName', '储热容量');
H2_SOC = value(model.h2.H2_SOC);
plot(time_hours, H2_SOC(1,1:Horizon), 'g-', 'LineWidth', 2, 'DisplayName', '储氢容量');
title('储能状态');
xlabel('时间 (h)');
ylabel('储能状态');
legend('Location', 'best');
grid on;

% 4. 氢能系统 - 使用MATLAB内置area函数
subplot(3, 2, 4);
mH2_prod = value(model.h2.mH2_prod);
H2_ch = value(model.h2.H2_ch);
H2_dis = value(model.h2.H2_dis);
H2_sale = value(model.h2.H2_sale);

area_data = [mH2_prod; H2_ch; H2_dis; H2_sale]';
h_area = area(time_hours, area_data, 'LineStyle', 'none');
title('氢能系统流量 (kg/h)');
xlabel('时间 (h)');
ylabel('质量流量 (kg/h)');
legend('产氢', '充氢', '放氢', '售氢', 'Location', 'best');
grid on;

% 5. 成本与碳排放
subplot(3, 2, 5);
cost_components = [
    value(model.cost.Cgrid_buy);
    value(model.cost.CHP.total);
    value(model.cost.IES_run);
    -getfield_or(model.h2, 'price_H2', 12) * sum(value(model.h2.H2_sale)) % 负值表示收入
];
cost_labels = {'购电成本', '燃料成本', '运维成本', '售氢收入'};
% 过滤掉负值或零值，避免饼图显示问题
valid_idx = cost_components > 0.01;
if sum(valid_idx) > 0
    pie(cost_components(valid_idx), cost_labels(valid_idx));
else
    text(0.5, 0.5, '无成本数据', 'HorizontalAlignment', 'center');
end
title('成本构成');

% 6. 碳排放构成
subplot(3, 2, 6);
co2_components = [
    value(model.CO2_buy_grid);
    value(model.CO2_chp);
    value(model.CO2_GB)
];
co2_labels = {'电网购电', 'CHP机组', '燃气锅炉'};
% 过滤掉零值
valid_idx = co2_components > 0.01;
if sum(valid_idx) > 0
    pie(co2_components(valid_idx), co2_labels(valid_idx));
else
    text(0.5, 0.5, '无碳排放数据', 'HorizontalAlignment', 'center');
end
title('碳排放构成');

sgtitle('综合能源系统调度结果');
end

function create_subsystem_detailed_plots()
global data model

Horizon = data.Horizon;
time_hours = 1:Horizon;

% 电力子系统详细图
figure('Position', [100, 100, 1200, 800]);

% 电力设备出力
subplot(2, 2, 1);
P_wt = value(model.p_wt) * 10000;
P_CHP = value(model.judge.P_CHP) * 10000;
P_elz = value(model.h2.P_elz) * 10000;
P_buy = value(model.judge.Pbuy) * 10000;

plot(time_hours, P_wt(1,:), 'c-', 'LineWidth', 2, 'DisplayName', 'WT1');
hold on;
if size(P_wt,1) >= 2, plot(time_hours, P_wt(2,:), 'c--', 'LineWidth', 2, 'DisplayName', 'WT2'); end
if size(P_wt,1) >= 3, plot(time_hours, P_wt(3,:), 'c:', 'LineWidth', 2, 'DisplayName', 'WT3'); end
if size(P_wt,1) >= 4, plot(time_hours, P_wt(4,:), 'c-.', 'LineWidth', 2, 'DisplayName', 'WT4'); end
plot(time_hours, P_CHP, 'r-', 'LineWidth', 2, 'DisplayName', 'CHP');
plot(time_hours, P_buy, 'b-', 'LineWidth', 2, 'DisplayName', '购电');
plot(time_hours, P_elz, 'm-', 'LineWidth', 2, 'DisplayName', '电解槽');
title('电力设备出力 (kW)');
xlabel('时间 (h)');
ylabel('功率 (kW)');
legend('Location', 'best');
grid on;

% 电池储能
subplot(2, 2, 2);
P_BT_charge = value(model.judge.P_BT_charge) * 10000;
P_BT_discharge = value(model.judge.P_BT_discharge) * 10000;
SOC_BT = value(model.judge.SOC);

yyaxis left
plot(time_hours, P_BT_charge(1,:), 'g-', 'LineWidth', 2, 'DisplayName', '充电');
hold on;
plot(time_hours, -P_BT_discharge(1,:), 'r-', 'LineWidth', 2, 'DisplayName', '放电');
ylabel('功率 (kW)');
yyaxis right
plot(time_hours, SOC_BT(1,1:Horizon)*100, 'b-', 'LineWidth', 2, 'DisplayName', 'SOC');
ylabel('SOC (%)');
title('电池储能运行');
xlabel('时间 (h)');
legend('Location', 'best');
grid on;

% 热力子系统
subplot(2, 2, 3);
H_CHP = value(model.judge.H_CHP);
H_GB = value(model.judge.H_GB);
H_rec = value(model.h2.H_rec);
if isfield(model.h2, 'H2B_heat')
    H2B_heat = value(model.h2.H2B_heat);
else
    H2B_heat = zeros(1, Horizon);
end

plot(time_hours, H_CHP, 'r-', 'LineWidth', 2, 'DisplayName', 'CHP产热');
hold on;
plot(time_hours, H_GB, 'b-', 'LineWidth', 2, 'DisplayName', '燃气锅炉');
plot(time_hours, H_rec, 'g-', 'LineWidth', 2, 'DisplayName', '电解余热');
plot(time_hours, H2B_heat, 'm-', 'LineWidth', 2, 'DisplayName', '氢锅炉');
title('热源出力 (kW)');
xlabel('时间 (h)');
ylabel('功率 (kW)');
legend('Location', 'best');
grid on;

% 储热系统
subplot(2, 2, 4);
H_HS_in = value(model.judge.H_HS_in);
H_HS_out = value(model.judge.H_HS_out);
W_HS = value(model.judge.W_HS);

yyaxis left
plot(time_hours, H_HS_in, 'g-', 'LineWidth', 2, 'DisplayName', '储热');
hold on;
plot(time_hours, -H_HS_out, 'r-', 'LineWidth', 2, 'DisplayName', '放热');
ylabel('功率 (kW)');
yyaxis right
plot(time_hours, W_HS(1,1:Horizon), 'b-', 'LineWidth', 2, 'DisplayName', '容量');
ylabel('容量 (kWh)');
title('储热系统运行');
xlabel('时间 (h)');
legend('Location', 'best');
grid on;

sgtitle('子系统详细运行状态');
end

function create_pareto_plot()
global data model

if ~isfield(model, 'Pareto') || isempty(model.Pareto)
    return;
end

figure('Position', [100, 100, 800, 600]);
Pareto = model.Pareto;

% 绘制Pareto前沿
plot(Pareto(:,1), Pareto(:,2), 'bo-', 'LineWidth', 2, 'MarkerSize', 8, 'MarkerFaceColor', 'b');
hold on;

% 标记端点
plot(data.G1_x1, data.G2_x1, 'ro', 'MarkerSize', 10, 'MarkerFaceColor', 'r', 'DisplayName', '最小成本');
plot(data.G1_x2, data.G2_x2, 'go', 'MarkerSize', 10, 'MarkerFaceColor', 'g', 'DisplayName', '最小碳排');

xlabel('总成本 (元)');
ylabel('碳排放 (kg CO₂)');
title('Pareto前沿 - 成本 vs 碳排放');
legend('Pareto解', '最小成本', '最小碳排', 'Location', 'best');
grid on;

% 添加数据标签
for i = 1:size(Pareto,1)
    text(Pareto(i,1), Pareto(i,2), sprintf('  P%d', i), ...
         'VerticalAlignment', 'bottom', 'HorizontalAlignment', 'left');
end

% 显示权衡信息
cost_range = max(Pareto(:,1)) - min(Pareto(:,1));
co2_range = max(Pareto(:,2)) - min(Pareto(:,2));
fprintf('Pareto前沿分析:\n');
fprintf('成本范围: %.0f 元 (%.1f%% 变化)\n', cost_range, cost_range/min(Pareto(:,1))*100);
fprintf('碳排范围: %.0f kg (%.1f%% 变化)\n', co2_range, co2_range/min(Pareto(:,2))*100);
if co2_range > 0
    fprintf('平均边际减排成本: %.2f 元/kg CO₂\n', cost_range/co2_range);
else
    fprintf('平均边际减排成本: 无法计算（碳排范围为零）\n');
end
end

% 工具函数
function v = getfield_or(s, name, defv)
if isfield(s, name) && ~isempty(s.(name))
    v = s.(name);
else
    v = defv;
end
end