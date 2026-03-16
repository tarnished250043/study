import pandas as pd
# 临时设置显示所有列
pd.set_option('display.max_columns', None)

# 读取三个表
order_df = pd.read_csv("D:\\Users\\21248\\Desktop\\美团项目\\06 美团业务选题-优惠券投放提效分析-数据1-order_detail.csv")
coupon_df = pd.read_csv("D:\\Users\\21248\\Desktop\\美团项目\\06 美团业务选题-优惠券投放提效分析-数据2-user_coupon_receive.csv")
visit_df = pd.read_csv("D:\\Users\\21248\\Desktop\\美团项目\\06 美团业务选题-优惠券投放提效分析-数据3-user_visit_detail.csv")
print(visit_df.head())#看看导入成功否

#转化时间对象
order_df['Pay_date'] = pd.to_datetime(order_df['Pay_date'])
coupon_df['Receive_date'] = pd.to_datetime(coupon_df['Receive_date'])
coupon_df['Start_date'] = pd.to_datetime(coupon_df['Start_date'])
coupon_df['End_date'] = pd.to_datetime(coupon_df['End_date'])
visit_df['Visit_date'] = pd.to_datetime(visit_df['Visit_date'])

# 1. 关联：订单表,获券表
analysis_df = pd.merge(
    order_df,
    coupon_df,
    on=['User_id', 'Coupon_id'],
    how='left'
)

#2. 处理空值：
analysis_df['Reduce_amount'] = analysis_df['Reduce_amount'].fillna(0)
analysis_df['Coupon_amt'] = analysis_df['Coupon_amt'].fillna(0)

# 合并后的结果
print(analysis_df.head())
# 新增加一列，计算领券到支付的时间差（天数）

analysis_df['gap_days'] = (analysis_df['Pay_date'] - analysis_df['Receive_date']).dt.days
# 打印一下，看看通常领券后几天会用掉

print(analysis_df[['User_id', 'gap_days']].dropna().head())

# 1. 剔除 User_id 为空的无效数据

analysis_df = analysis_df.dropna(subset=['User_id'])
# 2. 剔除异常值（比如实付金额太夸张的单子）

q_limit = analysis_df['Actual_pay'].quantile(0.99)
clean_df = analysis_df[analysis_df['Actual_pay'] < q_limit]
# 3. 将优惠券面额的 NaN 填补为 0（代表没用券，所以优惠为0）

analysis_df['Coupon_amt'] = analysis_df['Coupon_amt'].fillna(0)
analysis_df['Reduce_amount'] = analysis_df['Reduce_amount'].fillna(0)
# 4. 将券状态填补为 0（代表该订单属于“非领券转化”）

analysis_df['Coupon_status'] = analysis_df['Coupon_status'].fillna(0)

#--------------1. 优惠券的“诱导力”分析（核销率）---------------
# 计算总领券数（coupon_df 的长度）
total_received = len(coupon_df)
# 计算已使用的券（analysis_df 中 Coupon_id 不为空的订单量）
total_used = analysis_df['Coupon_id'].count()

# 核销率
usage_rate = total_used / total_received

print(f"优惠券整体核销率: {usage_rate:.2%}")
#--------------2. 实验组 vs 对照组（客单价对比）-------------
# 区分两组数据
with_coupon = analysis_df[analysis_df['Coupon_id'].notnull()]
no_coupon = analysis_df[analysis_df['Coupon_id'].isnull()]

# 计算平均实付金额（Actual_pay）
avg_pay_coupon = with_coupon['Actual_pay'].mean()
avg_pay_no = no_coupon['Actual_pay'].mean()

# 计算提升额（Lift）
lift = (avg_pay_coupon - avg_pay_no) / avg_pay_no
print(f"用券组平均实付: {avg_pay_coupon:.2f} 元")
print(f"原价组平均实付: {avg_pay_no:.2f} 元")
print(f"优惠券对客单价的提升幅度: {lift:.2%}")

#------------------3.ROI 投资回报率-------------
#计算“增量 ROI
avg_coupon = clean_df[clean_df['Coupon_id'].notnull()]['Actual_pay'].mean()
avg_no_coupon = clean_df[clean_df['Coupon_id'].isnull()]['Actual_pay'].mean()
used_count = clean_df['Coupon_id'].count()
total_subsidy = clean_df['Reduce_amount'].sum()

# 增量 GMV = 用券比原价多赚的部分
incremental_gmv = (avg_coupon - avg_no_coupon) * used_count
pro_roi = incremental_gmv / total_subsidy
print(f"修正后的增量 ROI: {pro_roi:.2f}")

#修正后的增量 ROI: -0.16,寻找原因
#------------------ 寻找“真·流失”原因（精准口径版） ------------------

# 1. 找出在这段业务时间内，【任何单子】都没下过的用户 ID（这才是真流失）
all_buying_users = order_df['User_id'].unique()
# 2. 找出领了券，但最终在整个订单表里都搜不到人的用户（领了券但一口没吃）
unconverted_user_ids = coupon_df[~coupon_df['User_id'].isin(all_buying_users)]['User_id'].unique()
# 3. 看看这些“领券后零消费”的用户里，有多少人在 visit_df 中依然活跃
lost_active_users_count = visit_df[visit_df['User_id'].isin(unconverted_user_ids)]['User_id'].nunique()
print(f"领券后【零消费】且近期活跃的真流失用户数: {lost_active_users_count}")
# 4. 计算这些人的占比（对比总人数 5W）
total_users = coupon_df['User_id'].nunique()
print(f"真流失活跃用户占比: {lost_active_users_count / total_users:.2%}")

# 导出一个 CSV 汇总表，Excel 直接双击就能开
summary_data = {
    "指标": ["原价组客单价", "用券组客单价", "增量ROI", "真流失人数"],
    "数值": [avg_pay_no, avg_pay_coupon, pro_roi, lost_active_users_count]
}
pd.DataFrame(summary_data).to_csv("美团项目结果汇总.csv", index=False, encoding='utf_8_sig')

# 1. 计算用券组的总实付（Actual_pay）+ 补贴金额（Reduce_amount）= 总成交额
total_gmv_with_coupon = clean_df[clean_df['Coupon_id'].notnull()]['Actual_pay'].sum() + \
                        clean_df[clean_df['Coupon_id'].notnull()]['Reduce_amount'].sum()

# 2. 总补贴投入
total_cost = clean_df['Reduce_amount'].sum()

# 3. 普通 ROI
common_roi = total_gmv_with_coupon / total_cost
print(f"普通 ROI: {common_roi:.2f}")