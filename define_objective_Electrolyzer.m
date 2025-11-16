function define_objective_Electrolyzer()
global data model

% ---------- 电价与维度体检 ----------
assert(isfield(data,'mpc') && isfield(data.mpc,'cost'), 'data.mpc.cost 缺失');
price_buy = data.mpc.cost(1,:);
price_buy(~isfinite(price_buy)) = 0;
price_sell = 0.49;%0.49

% ---------- 电费 ----------
% Pbuy 已非负（约束中已限定），单位换算乘 10000
model.cost.Cgrid_buy = sum((10000*model.judge.Pbuy) .* price_buy);
model.cost.Cgrid     = model.cost.Cgrid_buy;

% ---------- 碳排 ----------
%% calculate CO2
%购电部分产生的CO2
model.CO2_buy_grid = 0.5810 * sum(10000*model.judge.Pbuy(:));
%data.E_G表示六台发电机组的机组节点碳势，碳排放等于节点碳势乘以出力乘以时间
% 机组碳势 * 出力（电与热）
P_g = [ 10000*model.p_wt(1,:);          % WT1
        10000*model.judge.P_CHP;        % CHP (电)
        10000*model.p_wt(2,:);          % WT2
        10000*model.p_wt(3,:);          % WT3
        10000*model.p_wt(4,:); ];       % WT4          % 5 x H
%5*24,10是chp，其他的都是风力发电机和蓄电池
p_H = [ model.judge.H_CHP;              % CHP (热)
        model.judge.H_GB ];             % GB (热)      % 2 x H
%1*24,6/51节点热网管道都只有一个热源点

% 节点碳势（单位按你原数据，/1000 后转成 tCO2/单位）
data.E_G = ([0; 443; 0; 0; 0]/1000)';   % 1x5
data.E_H = ([443.0; 516]/1000)';        % 1x2

CO2_G = sum( (data.E_G * P_g) , 'all' );  % 1xH -> 标量
CO2_H = sum( (data.E_H * p_H) , 'all' );  % 1xH -> 标量

model.CO2_chp      = CO2_G;
model.CO2_grid     = model.CO2_buy_grid;
model.CO2_GB       = 0.516 * sum(model.judge.H_GB(:));   % 若需与 E_H 保持一致，这里已在上面算进 CO2_H
model.CO2_CHP_all  = 0.443 * ( sum(model.judge.H_CHP(:)) + sum(10000*model.judge.P_CHP(:)) );

model.CO2_all = CO2_G + CO2_H + model.CO2_buy_grid;
model.CO2_e   = CO2_G + model.CO2_buy_grid;

% ---------- IES运行成本 ----------
% CHP 燃料（注：原式：c_gas*(P_CHP/0.3 + H_GB/0.99)；沿用你的写法）
c_gas = 0.575; %0.571
model.cost.CHP.coal  = c_gas*( sum(10000*model.judge.P_CHP(:))/0.3 + sum(model.judge.H_GB(:))/0.99 ); %CHP机组煤耗成本
model.cost.CHP.total = model.cost.CHP.coal; %CHP机组总成本

% 运维（去掉 abs：相关变量已非负）
K_ESS = 0.01685;%运行维护费用
K_CHP = 0.0480;%CHP机组运行维护
K_WT  = 0.02;%风机运行维护费用
K_TST = 0.013;
K_GB  = 0.0457;

ess_om = K_ESS*( sum(10000*model.judge.P_BT_charge(:)) + sum(10000*model.judge.P_BT_discharge(:)) );
tst_om = K_TST*( sum(model.judge.H_HS_in(:)) + sum(model.judge.H_HS_out(:)) );
wt_om  = K_WT * sum(10000*model.p_wt(:));
chp_om = K_CHP*( sum(10000*model.judge.P_CHP(:)) + sum(model.judge.H_CHP(:)) );
gb_om  = K_GB * sum(model.judge.H_GB(:));

model.cost.IES_run = ess_om + tst_om + wt_om + chp_om + gb_om;%运行成本

% ---------- 目标 ----------
model.cost_obj = model.cost.IES_run + model.cost.CHP.total + model.cost.Cgrid;
model.CO2_obj  = model.CO2_all;
model.obj1     = model.cost_obj;  % 成本
model.obj2     = model.CO2_obj;   % 碳排

%% ====== 新增：电解槽 + 氢储 + 卖氢（成本/收益/碳）======
if isfield(model,'h2')
    ef = getfield_or(data,'grid_ef',0.581);    % kg/kWh
    price_H2 = getfield_or(data.h2,'price_H2',12);    % 元/kg
    c_water  = getfield_or(data.h2,'c_water',0.003);  % 元/kgH2
    K_ELZ    = getfield_or(data.h2,'K_ELZ',0.02);     % 元/kWh

    % 成本：电解耗电（买电电价）+ 运维 + 水
    C_elz_elec  = sum( (10000*model.h2.P_elz).*price_buy );
    C_elz_om    = K_ELZ * sum(10000*model.h2.P_elz);
    C_elz_water = c_water * sum(model.h2.mH2_prod);
    % 收入：卖氢
    R_H2        = price_H2 * sum(model.h2.H2_sale);

    % 合并到成本/目标
    model.cost_obj = model.cost_obj + C_elz_elec + C_elz_om + C_elz_water - R_H2;
    model.obj1     = model.cost_obj;

    % 碳核算：电解耗电引致 CO₂
    model.CO2_all  = model.CO2_all + ef * sum(10000*model.h2.P_elz);
    model.CO2_obj  = model.CO2_all;
    model.obj2     = model.CO2_obj;
end

%% 准备求Pareto
% 改进求解器设置：增加时间限制，降低精度要求
model.ops = sdpsettings( ...
        'solver',  'mosek', ...
        'verbose', 2, ...
        'mosek.MSK_DPAR_MIO_TOL_REL_GAP', 5e-2, ...   % 降低MIP相对gap要求
        'mosek.MSK_DPAR_MIO_TOL_ABS_GAP', 1e-2, ...   % 降低MIP绝对gap要求
        'mosek.MSK_DPAR_MIO_MAX_TIME',    600, ...    % 增加时间限制到600秒
        'mosek.MSK_DPAR_INTPNT_CO_TOL_PFEAS', 1e-4, ... % 降低原始可行性容忍度
        'mosek.MSK_DPAR_INTPNT_CO_TOL_DFEAS', 1e-4, ... % 降低对偶可行性容忍度
        'mosek.MSK_DPAR_INTPNT_CO_TOL_REL_GAP', 1e-4, ... % 降低相对gap容忍度
        'mosek.MSK_IPAR_NUM_THREADS',     0);         % 0=由MOSEK自行决定；也可设为物理核数

% 先确认可行性（仅约束，无目标）
fprintf('\n[CHECK] Feasibility only (no objective)\n');
sol_chk = optimize(model.st, [], model.ops);
fprintf('  problem=%d, info=%s\n', sol_chk.problem, sol_chk.info);

if sol_chk.problem ~= 0
    fprintf('可行性检查失败，尝试调试约束...\n');
    debugConstraints();
end

%% 极小成本
fprintf('\n[MIN COST]\n');
model.sol = optimize(model.st,model.obj1,model.ops);
fprintf('  problem=%d, info=%s\n', model.sol.problem, model.sol.info);
if model.sol.problem==0
    cost_val = value(model.cost_obj);
    co2_val  = value(model.CO2_obj);
    fprintf('  cost=%.6g, CO2=%.6g\n', cost_val, co2_val);
    data.G1_x1 = value(model.obj1);
    data.G2_x1 = value(model.obj2);
else
    % 若失败，给出排查建议
    warning('MinCost 求解未成功。');
    if model.sol.problem == 1
        fprintf('问题可能不可行，尝试放宽约束...\n');
    elseif model.sol.problem == -1
        fprintf('求解器达到时间限制，考虑进一步增加求解时间或简化模型。\n');
    end
end

%% 极小碳排
fprintf('\n[MIN CO2]\n');
model.sol = optimize(model.st,model.obj2,model.ops);
fprintf('  problem=%d, info=%s\n', model.sol.problem, model.sol.info);
if model.sol.problem==0
    cost_val = value(model.cost_obj);
    co2_val  = value(model.CO2_obj);
    fprintf('  cost=%.6g, CO2=%.6g\n', cost_val, co2_val);
    data.G1_x2 = value(model.obj1);
    data.G2_x2 = value(model.obj2);
else
    warning('MinCO2 求解未成功。');
    if model.sol.problem == 1
        fprintf('问题可能不可行。\n');
    elseif model.sol.problem == -1
        fprintf('求解器达到时间限制。\n');
    end
end

end

% ---- 小工具 ----
function v = getfield_or(s, name, defv)
  if isfield(s,name) && ~isempty(s.(name))
      v = s.(name);
  else
      v = defv;
  end
end

% ---- 调试约束 ----
function debugConstraints()
global model

fprintf('\n=== 开始约束调试 ===\n');

% 检查约束数量
fprintf('总约束数量: %d\n', length(model.st));

% 检查约束类型
constr_types = unique(cellfun(@class, model.st, 'UniformOutput', false));
fprintf('约束类型: %s\n', strjoin(constr_types, ', '));

fprintf('=== 约束调试结束 ===\n\n');
end