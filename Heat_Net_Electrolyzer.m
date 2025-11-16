%% 热网建模
function Heat_Net_Electrolyzer()
global data model

%% 参数设置
C_water   = 4200;
density_w = 1;
n_H_EX    = 0.98; %#ok<NASGU>
delta_t   = 1;

% —— 用于除法的安全下限常量（防除零/NaN）——
eps_q   = 1e-6;     % 质量流量最小值 t/h
eps_pos = 1e-12;    % 通用极小正数（直径/长度/热参等）

% 管道参数
% ===== 取数据（Initialize 里已清洗 NaN/Inf，这里再兜底一次） =====
pipe_info = data.heat.pipe_info;  pipe_info(~isfinite(pipe_info)) = 0;
node_info = data.heat.node_info;  node_info(~isfinite(node_info)) = 0;

pipe_fnode = pipe_info(:,1)+1;
pipe_tnode = pipe_info(:,2)+1;
L_pipe     = pipe_info(:,3);
D_pipe     = pipe_info(:,4);
rough_pipe = pipe_info(:,5); %#ok<NASGU>
R_pipe     = pipe_info(:,6)/1000;
q_pipe     = pipe_info(:,9);
t_bs_in    = pipe_info(:,10); t_bs_in(~isfinite(t_bs_in)) = 65;
t_br_in    = pipe_info(:,11); t_br_in(~isfinite(t_br_in)) = 35;

% 节点参数
node_type  = node_info(:,2);
T_s_border = node_info(:,3:4); %#ok<NASGU>
T_r_border = node_info(:,5:6); %#ok<NASGU>
Pl_min     = 50000; %#ok<NASGU>
T_out      = -25*data.heat.T_out'; % 24x1

%% 变量
data.num.Nunits_HS = 1;
model.judge.W_HS     = sdpvar(data.num.Nunits_HS,data.Horizon+1 ,'full');
model.judge.H_HS_in  = sdpvar(data.num.Nunits_HS,data.Horizon,'full');
model.judge.U_HS_in  = binvar(data.num.Nunits_HS,data.Horizon,'full');
model.judge.H_HS_out = sdpvar(data.num.Nunits_HS,data.Horizon,'full');
model.judge.U_HS_out = binvar(data.num.Nunits_HS,data.Horizon,'full');

model.heat_judge.T_s_in        = sdpvar(data.heat.num_pipe,data.Horizon,'full');
model.heat_judge.T_r_in        = sdpvar(data.heat.num_pipe,data.Horizon,'full');
model.heat_judge.T_s_out       = sdpvar(data.heat.num_pipe,data.Horizon,'full');
model.heat_judge.T_r_out       = sdpvar(data.heat.num_pipe,data.Horizon,'full');
model.heat_judge.T_s_delay_out = sdpvar(data.heat.num_pipe,data.Horizon,'full');
model.heat_judge.T_r_delay_out = sdpvar(data.heat.num_pipe,data.Horizon,'full');
model.heat_judge.T_s_node      = sdpvar(data.heat.num_node,data.Horizon,'full');
model.heat_judge.T_r_node      = sdpvar(data.heat.num_node,data.Horizon,'full');

model.heat_judge.pd   = sdpvar(data.Horizon,data.heat.num_load,'full');   % 24 x Nload
model.heat_judge.t_in = sdpvar(data.heat.num_load,data.Horizon+1,'full'); % Nload x 25

% 锅炉
model.judge.H_GB = sdpvar(1 ,data.Horizon,'full');
model.judge.U_GB = binvar(1 ,data.Horizon,'full');
for t = 1:data.Horizon
    model.st = [model.st, 0 <= model.judge.H_GB(:,t) <= 10000];
    model.st = [model.st, 0 <= model.judge.U_GB(:,t) <= 1];
end
for t = 2:data.Horizon
    model.st = [model.st, -2500 <= model.judge.H_GB(:,t)-model.judge.H_GB(:,t-1) <= 2500];
end

%% 储热设备
model.st = [model.st, model.judge.W_HS(1,1) == 1500];
Self_h_loss=0.03; n_in=0.95; n_out=0.95;
model.st = [model.st, model.judge.U_HS_in+model.judge.U_HS_out <= 1];
for k=1:data.num.Nunits_HS
    model.st = [model.st, 0 <= model.judge.H_HS_out(k,:) <= model.judge.U_HS_out(k,:)*1500];
    model.st = [model.st, 0 <= model.judge.H_HS_in(k,:)  <= model.judge.U_HS_in(k,:)*2000];
end
for t = 2:data.Horizon+1
    model.st = [model.st, model.judge.W_HS(:,t) == ...
        model.judge.W_HS(:,t-1)*(1-Self_h_loss) + (n_in*model.judge.H_HS_in(:,t-1) - model.judge.H_HS_out(:,t-1)/n_out)];
end
model.st = [model.st, model.judge.W_HS(:,1) == model.judge.W_HS(:,end)];
model.st = [model.st, 300 <= model.judge.W_HS(:), model.judge.W_HS(:) <= 4000];

%% 节点法：延时与热损
% ===== 延时与热损（仅在除法处做分母保护） =====
q_div = max(q_pipe, eps_q);
D_eff = max(D_pipe, eps_pos);
L_eff = max(L_pipe, eps_pos);

area = (pi/4) * (D_eff.^2);                 % m^2

r_p = ceil((density_w*(area).*L_eff) ./ (q_div*delta_t)) - 1;
r_p(~isfinite(r_p)) = 0; r_p = min(r_p, 1e6);

R_p = (1 + r_p) .* q_div * delta_t;
k_p = (R_p - density_w*(area).*L_eff) ./ (q_div*delta_t); k_p(~isfinite(k_p)) = 0;

den_np = max(density_w*C_water*area, eps_pos);
arg = -R_pipe .* (delta_t*3600) .* (r_p + 3/2 - k_p) ./ den_np; arg(~isfinite(arg))=0;
n_p = 1 - exp(arg); n_p(~isfinite(n_p))=0;

for t=1:data.Horizon
    for j=1:data.heat.num_pipe
        time_delay1 = t-r_p(j,1)-1;
        time_delay2 = t-r_p(j,1);
        if time_delay1 <= 0
            T_s_in1 = t_bs_in(j,1);
            T_r_in1 = t_br_in(j,1);
        else
            T_s_in1 = model.heat_judge.T_s_in(j,t-1-r_p(j,1));
            T_r_in1 = model.heat_judge.T_r_in(j,t-1-r_p(j,1));
        end
        if time_delay2<=0
            T_s_in2 = t_bs_in(j,1);
            T_r_in2 = t_br_in(j,1);
        else
            T_s_in2 = model.heat_judge.T_s_in(j,t-r_p(j,1));
            T_r_in2 = model.heat_judge.T_r_in(j,t-r_p(j,1));
        end
        model.heat_judge.T_s_delay_out(j,t) = (1-k_p(j,1))*T_s_in1 + k_p(j,1)*T_s_in2;
        model.heat_judge.T_r_delay_out(j,t) = (1-k_p(j,1))*T_r_in1 + k_p(j,1)*T_r_in2;
    end
end

% 延时 + 热损（逐元素）
rhs_s = ((1-n_p)*ones(1,data.Horizon)).*(model.heat_judge.T_s_delay_out-ones(data.heat.num_pipe,1)*T_out') ...
        + ones(data.heat.num_pipe,1)*T_out';
rhs_r = ((1-n_p)*ones(1,data.Horizon)).*(model.heat_judge.T_r_delay_out-ones(data.heat.num_pipe,1)*T_out') ...
        + ones(data.heat.num_pipe,1)*T_out';
lhs_s = model.heat_judge.T_s_out;  
lhs_r = model.heat_judge.T_r_out;
model.st = [model.st, lhs_s(:) == rhs_s(:), lhs_r(:) == rhs_r(:)];

%% 节点热平衡
source_node = find(node_type==0);
load_node   = find(node_type==2);
in_node     = find(node_type==1);

% 中间节点
for k=1:numel(in_node)
    p = in_node(k,1);
    up_pipe   = find(pipe_tnode==p);
    down_pipe = find(pipe_fnode==p);

    m_all   = zeros(data.heat.num_pipe,data.Horizon);
    m_r_all = zeros(data.heat.num_pipe,data.Horizon);
    sum_qout_r = 0;

    for ii=1:numel(up_pipe)
        up_pipe_m = q_pipe(up_pipe(ii),1);
        m_all(up_pipe(ii),:) = up_pipe_m*ones(1,data.Horizon);
        sum_qout_r = sum_qout_r + up_pipe_m;
    end
    for ii=1:numel(down_pipe)
        up_pipe_r_m = q_pipe(down_pipe(ii),1);
        m_r_all(down_pipe(ii),:) = up_pipe_r_m*ones(1,data.Horizon);
    end

    h_s_all = sum(m_all   .* model.heat_judge.T_s_out, 1); % 1xH
    h_r_all = sum(m_r_all .* model.heat_judge.T_r_out, 1); % 1xH

    Tsnode = model.heat_judge.T_s_node(p,:)*sum_qout_r; Tsnode_vec = Tsnode(:);
    Trnode = model.heat_judge.T_r_node(p,:)*sum_qout_r; Trnode_vec = Trnode(:);
    hs_vec = h_s_all(:);
    hr_vec = h_r_all(:);
    model.st = [model.st, Tsnode_vec == hs_vec];
    model.st = [model.st, Trnode_vec == hr_vec];

    % 节点温度与相连管道端温一致（避免链式索引）
    for ii=1:numel(down_pipe)
        lhs = model.heat_judge.T_s_node(p,:);
        rhs = model.heat_judge.T_s_in(down_pipe(ii),:);
        model.st = [model.st, lhs(:) == rhs(:)];
    end
    for ii=1:numel(up_pipe)
        lhs = model.heat_judge.T_r_node(p,:);
        rhs = model.heat_judge.T_r_in(up_pipe(ii),:);
        model.st = [model.st, lhs(:) == rhs(:)];
    end
end

% 复合热源（来自电解余热/氢锅炉）
extraH = 0;
if isfield(model,'H_extra_src'), extraH = model.H_extra_src; end

% 源节点
for s=1:numel(source_node)
    p = find(pipe_fnode==source_node(s,1));
    if isempty(p), continue; end
    p_use = p(1);

    lhs1 = model.heat_judge.T_s_node(source_node(s,1),:);
    rhs1 = model.heat_judge.T_s_in(p_use,:);
    model.st = [model.st, lhs1(:) == rhs1(:)];

    lhs2 = model.heat_judge.T_r_node(source_node(s,1),:);
    rhs2 = model.heat_judge.T_r_out(p_use,:);
    model.st = [model.st, lhs2(:) == rhs2(:)];

    lhs = ( model.judge.H_CHP(s,:) + model.judge.H_GB(s,:) + model.judge.H_HS_out(s,:) ...
        - model.judge.H_HS_in(s,:) + extraH(source_node(s),:)  );
    rhs = ( C_water*q_pipe(p_use,1)/3600 ) * ...
          ( model.heat_judge.T_s_node(source_node(s,1),:) - ...
          model.heat_judge.T_r_node(source_node(s,1),:) );
    model.st = [model.st, lhs(:) == rhs(:)];
end

% 负荷节点
for l=1:numel(load_node)
    p = find(pipe_tnode==load_node(l,1));
    if isempty(p), continue; end
    p_use = p(1);

    lhs1 = model.heat_judge.T_s_node(load_node(l,1),:);
    rhs1 = model.heat_judge.T_s_out(p_use,:);
    model.st = [model.st, lhs1(:) == rhs1(:)];

    lhs2 = model.heat_judge.T_r_node(load_node(l,1),:);
    rhs2 = model.heat_judge.T_r_in(p_use,:);
    model.st = [model.st, lhs2(:) == rhs2(:)];

    lhs = (model.heat_judge.pd(:,l))';
    rhs = ( C_water*q_pipe(p_use,1)/3600 ) * ...
          ( model.heat_judge.T_s_node(load_node(l,1),:) - model.heat_judge.T_r_node(load_node(l,1),:) );
    model.st = [model.st, lhs(:) == rhs(:)];
end

% CHP 热-电耦合（逐元素）
model.st = [model.st, model.judge.H_CHP(:) == (2.3*10000) * model.judge.P_CHP(:)];

% 温度上下界（逐元素）- 放宽约束范围
% 原约束：65 <= T_s <= 95, 35 <= T_r <= 60
% 放宽为：60 <= T_s <= 100, 30 <= T_r <= 65
model.st = [model.st, 60 <= model.heat_judge.T_s_in(:),  model.heat_judge.T_s_in(:)  <= 100];
model.st = [model.st, 60 <= model.heat_judge.T_s_out(:), model.heat_judge.T_s_out(:) <= 100];
model.st = [model.st, 30 <= model.heat_judge.T_r_in(:),  model.heat_judge.T_r_in(:)  <= 65];
model.st = [model.st, 30 <= model.heat_judge.T_r_out(:), model.heat_judge.T_r_out(:) <= 65];

%% 建筑热动态与舒适
N            = data.heat.build_info(:,5);
h_load_place = data.heat.build_info(:,2); %#ok<NASGU>
C_air        = data.heat.build_info(:,3).*N;
R_s          = data.heat.build_info(:,4)./max(N,1);
C_air_eff = max(C_air, eps_pos);
R_s_eff   = max(R_s,   eps_pos);

Adecay = exp( (-delta_t*ones(data.heat.num_load,1)) ./ (R_s_eff(:,1).*C_air_eff(:,1)) );
Adecay(~isfinite(Adecay)) = 0;

for t=2:data.Horizon
    rhs_t = Adecay .* model.heat_judge.t_in(:,t-1) + ...
            (1 - Adecay) .* ( R_s(:,1) .* (model.heat_judge.pd(t-1,:))' + T_out(t-1,1) );
    model.st = [model.st, model.heat_judge.t_in(:,t) == rhs_t];
end
rhs25 = Adecay .* model.heat_judge.t_in(:,24) + ...
        (1 - Adecay) .* ( R_s(:,1) .* (model.heat_judge.pd(24,:))' + T_out(24,1) );
model.st = [model.st, model.heat_judge.t_in(:,25) == rhs25];

% 放宽室内温度约束
model.st = [model.st, 15 <= model.heat_judge.t_in(:), model.heat_judge.t_in(:) <= 30];
end