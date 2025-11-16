function Electrolyzer_H2()
% 电解制氢 + 氢储 + 复合用热（余热回收 + 可选氢锅炉）
% 与当前全局数据/模型风格一致（MOSEK 友好：线性/二阶锥）

global data model
H = data.Horizon;

%% ---------- 参数（来自 Initialize 中 data.h2，若不存在给默认） ----------
if ~isfield(data,'h2'), data.h2 = struct(); end

g = @getfield_or;                   % 小工具函数（见文件末尾）
Pmax     = g(data.h2,'P_elz_max',   0.30);   % 电解槽功率上限 [p.u. 与其它P一致；目标里*10000换MW]
etaH2    = g(data.h2,'eta_elz',     0.020);  % 产氢效率 [kg/kWh_e] 典型20~22g/Wh
alphaQ   = g(data.h2,'alpha_q',     0.20);   % 余热回收系数（电->热），~0.2~0.3
bus_elz  = g(data.h2,'bus_elz',     12);     % 电解槽接入电节点（1..num_node）
hnode_src= g(data.h2,'hnode_source',1);      % 余热/氢锅炉注入的热网源节点（与 Heat_Net 源一致）
% 氢储
Emax     = g(data.h2,'H2_Emax',     800);    % 氢仓容量 [kg] 增加到800
Cmax     = g(data.h2,'H2_Cmax',     80);     % 充氢上限 [kg/h] 增加到80
Dmax     = g(data.h2,'H2_Dmax',     80);     % 放氢上限 [kg/h] 增加到80
etaC     = g(data.h2,'eta_c',       0.98);   % 充效率
etaD     = g(data.h2,'eta_d',       0.98);   % 放效率
selfLoss = g(data.h2,'self_loss',   0.001);  % 自放电（每小时）
% 氢锅炉（可选）
useH2B   = g(data.h2,'use_h2_boiler', true);
etaHB    = g(data.h2,'eta_h2_boiler',0.95);  % 氢锅炉效率（H2化学能->热）
LHV_H2   = g(data.h2,'LHV_H2',      33.33);  % kWh/kg
% 可转移碳负荷（约束/价格）
useCO2Cap = g(data.h2,'use_co2_cap', true);
CO2cap    = g(data.h2,'co2_cap',    inf);    % 电解消耗电引致的 CO2 上限 [kg]
gridEF    = g(data,'grid_ef',       0.581);  % 电网排放因子 [kg/kWh]

%% ---------- 决策变量 ----------
% P_elz: 电解槽功率（消纳电）
model.h2.P_elz      = sdpvar(1,H,'full'); % 电解槽功率(p.u.)
% 产氢量（决策变量便于绑定），可直接用线性等式与 P_elz 挂钩
model.h2.mH2_prod   = sdpvar(1,H,'full');   % [kg/h]
% 氢储
model.h2.H2_ch      = sdpvar(1,H,'full');   % 充氢 [kg/h]
model.h2.H2_dis     = sdpvar(1,H,'full');   % 放氢 [kg/h]
model.h2.H2_SOC     = sdpvar(1,H+1,'full'); % [kg]
% 互斥二进制（MOSEK OK）
model.h2.U_ch       = binvar(1,H,'full');
model.h2.U_dis      = binvar(1,H,'full');
% 卖氢（可外售）
model.h2.H2_sale    = sdpvar(1,H,'full');   % [kg/h]
% 氢锅炉产热（可选）
if useH2B
    model.h2.H2B_heat = sdpvar(1,H,'full'); % [kW_th]
else
    model.h2.H2B_heat = zeros(1,H);
end
% 电解余热回收
model.h2.H_rec      = sdpvar(1,H,'full');   % [kW_th]

%% ---------- 约束 ----------
% 功率与产氢、余热线性耦合
model.st = [model.st, 0 <= model.h2.P_elz(:) <= Pmax];                         % p.u.
model.st = [model.st, model.h2.mH2_prod(:) == etaH2 * (10000 * model.h2.P_elz(:))];  % kg/h
model.st = [model.st, model.h2.H_rec(:)   == alphaQ * (10000 * model.h2.P_elz(:))];  % kW_th

% 充放互斥与上下限
model.st = [model.st, model.h2.U_ch + model.h2.U_dis <= 1];
model.st = [model.st, 0 <= model.h2.H2_ch   <= model.h2.U_ch * Cmax];
model.st = [model.st, 0 <= model.h2.H2_dis  <= model.h2.U_dis * Dmax];
model.st = [model.st, 0 <= model.h2.H2_sale <= Dmax];  % 也可单设上限

% SOC 动力学（含自损耗）
% 产氢 = 进入储仓 + 卖出 + 给锅炉消耗（若启用）
if useH2B
    % H2B 热量与氢消耗： H2B_heat = etaHB * (H2_to_boiler * LHV_H2 * 1000) [kW]
    % => H2_to_boiler = H2B_heat / (etaHB * LHV_H2 * 1000)
    H2_to_boiler = sdpvar(1,H,'full'); % [kg/h]
    model.h2.H2_to_boiler = H2_to_boiler;
    model.st = [model.st, model.h2.H2B_heat(:) == etaHB * (H2_to_boiler(:) * LHV_H2 * 1000)];
else
    H2_to_boiler = zeros(1,H);
end

for t = 1:H
    % 产氢流平衡：mH2_prod = H2_ch + H2_sale + H2_to_boiler + (放氢，从仓出来)
    % 我们将放氢 -> 负项写入 SOC 等式里，不再重复计入这里（避免重复）
    % 因此：mH2_prod = H2_ch + H2_sale + H2_to_boiler
    model.st = [model.st, model.h2.mH2_prod(t) == model.h2.H2_ch(t) + model.h2.H2_sale(t) + H2_to_boiler(t)];
    % SOC
    model.st = [model.st, model.h2.H2_SOC(t+1) == ...
        (1 - selfLoss)*model.h2.H2_SOC(t) + etaC*model.h2.H2_ch(t) - (1/etaD)*model.h2.H2_dis(t)];
end
% 首末一致 + 上下界 + 初值
model.st = [model.st, model.h2.H2_SOC(1) == model.h2.H2_SOC(end)];
model.st = [model.st, 0 <= model.h2.H2_SOC(:) <= Emax];

% 可转移碳负荷：给电解电耗加碳预算（可关）
if useCO2Cap && isfinite(CO2cap)
    % 电解引致 CO2 = sum_t (P_elz[t]*10000 [kW] * 1h) * gridEF [kg/kWh]
    model.st = [model.st, gridEF * sum(10000 * model.h2.P_elz) <= CO2cap];
end

%% ---------- 与电网/热网耦合（只做"注入矩阵"，不改你已有结构） ----------
% 注入到配电网的"消耗"——当作"额外负荷"从节点注入功率里扣掉
nb = data.E_net.num_node;
Pelz_all = zeros(nb,H);        % nb x H
Pelz_all(bus_elz,:) = model.h2.P_elz;   % p.u.
model.P_extra_load = Pelz_all; % 供 DistFlow 扣减

% 注入到热网的热源：余热 + 氢锅炉（可选）
% 与 Heat_Net 源节点相同位置注入（单位: kW_th）
nh = data.heat.num_node;
Hsrc = zeros(nh,H);
Hsrc(hnode_src,:) = model.h2.H_rec + model.h2.H2B_heat;
if ~isfield(model,'H_extra_src'), model.H_extra_src = zeros(nh,H); end
model.H_extra_src = model.H_extra_src + Hsrc;

end

% ---- 工具函数 ----
function v = getfield_or(s, name, defv)
  if isfield(s,name) && ~isempty(s.(name))
      v = s.(name);
  else
      v = defv;
  end
end