--       导入数据    --
SET GLOBAL local_infile = 1;-- 允许读取本地文件
SET SQL_SAFE_UPDATES = 0;-- 关闭安全更新模式
SET autocommit = 1;
SET unique_checks = 1;
SET foreign_key_checks = 1;-- 关闭自动提交，关闭唯一性检查，关闭外键约束，检查增快导入数据速度，导入完记得改回去
create database if not exists tianchiproject;
use tianchiproject;
create table UserBehavior(
`user_id` int,
`item_id` int,
`category_id` int,
`behavior_type` varchar(20),
`timestamp` int
);
load data  infile 'C:/ProgramData/MySQL/MySQL Server 8.0/Uploads/UserBehavior.csv' 
into table UserBehavior 
fields terminated by','optionally enclosed by '"' escaped by '"' -- 字段用逗号分隔，字段可能被双引号包裹
lines terminated by '\n' -- 行分隔符：换行
IGNORE 1 LINES;-- 忽略第一行表名

select *from UserBehavior
limit 5;
--      清洗数据   --
-- 改字段名
alter table UserBehavior change timestamp timestamps int;
-- 检查空值
select * from UserBehavior where user_id is null;
select * from UserBehavior where item_id is null;
select * from UserBehavior where category_id is null;
select * from UserBehaviort where behavior_type is null;
select * from UserBehavior where timestamps is null;
-- 检查重复
select user_id,item_id,timestamps from UserBehavior
group by user_id,item_id,timestamps-- 进行分组，组内数据大于1则有重复
having count(*)>1;
-- 检查到有重复，进行去重（没有则忽略）

CREATE TABLE UserBehavior_New LIKE UserBehavior;-- 创建一个和原表结构完全一样的新表
INSERT INTO UserBehavior_New (user_id, item_id, category_id, behavior_type, timestamps)
SELECT user_id, item_id, category_id, behavior_type, timestamps
FROM UserBehavior
GROUP BY user_id, item_id, category_id, behavior_type, timestamps; 
commit;
-- 这里用 GROUP BY 比 DISTINCT 在处理亿级数据时更稳
-- 如果c盘空间不够，改my.ini配置文件里面的datadir，同时记得拷贝原来的Data到要转移的目标盘文件夹下面，如果改了不生效看这个https://blog.csdn.net/Keirakee/article/details/144792085

-- DROP TABLE IF EXISTS UserBehavior;
-- RENAME TABLE UserBehavior_New TO UserBehavior;-- 这里是删除旧表，新表改名为旧表代替
show variables like '%_buffer%';-- 修改Buffer值，根据物理内存来分配大一点提升运行速度
set global innodb_buffer_pool_size=17179869184;
alter table UserBehavior add datetimes timestamp(0);-- 给表新增一列 datetimes，类型是 timestamp(0)（秒后面的位数为0，不存在毫秒）
update  UserBehavior set datetimes=from_unixtime(timestamps);--  把 timestamps（Unix 时间戳）转成标准日期时间，存到 datetimes 列
-- 区分 dates,times,hours(有两种方法)
alter table UserBehavior add dates char(10);
alter table UserBehavior add times char(8);
alter table UserBehavior add hours char(2);-- 新增列
update  UserBehavior set dates=substring(datetimes,1,10);
update  UserBehavior set times=substring(datetimes,12,8);
update  UserBehavior set hours=substring(datetimes,12,2);
select*from UserBehavior limit 5;-- 这是物理法update增加列
-- 可以采用虚拟列，这种方法不占硬盘空间，而且执行速度是秒级的
ALTER TABLE UserBehavior DROP COLUMN dates, DROP COLUMN times, DROP COLUMN hours;
ALTER TABLE UserBehavior 
ADD COLUMN dates DATE GENERATED ALWAYS AS (DATE(datetimes)) VIRTUAL,
ADD COLUMN times TIME GENERATED ALWAYS AS (TIME(datetimes)) VIRTUAL,
ADD COLUMN hours TINYINT GENERATED ALWAYS AS (HOUR(datetimes)) VIRTUAL;
-- 去掉异常 
select max(datetimes),min(datetimes) from  UserBehavior;-- 先查有没有时间异常的
-- 发现异常，删除异常
delete from  UserBehavior
where datetimes <'2017-11-25 00:00:00'
or datetimes>'2017-12-03 23:59:59';
-- 时间戳清洗后出现新的null值也要删除
select*  from UserBehavior where dates is null;
delete from UserBehavior where dates is null;
-- 看看数据清洗完后还有剩多少
select 
count(1) from UserBehavior;-- 剩100095181条
--      获客情况    --
-- pv
select dates,count(*)  as 'pv'  from c
where behavior_type='pv'
group by dates;
-- uv
select dates,count(distinct user_id) 'uv'  from UserBehavior
where behavior_type='pv'
group by dates;
select * from UserBehavior limit 5;
-- 创建一个表存储真实数据
create table pv_uv_puv (
dates char(10),
pv int,
uv int,
puv decimal(10,3)
);
insert into pv_uv_puv
select dates,count(*) 'pv',count(distinct user_id) 'uv',round(count(*) /count(distinct user_id),3) 'pv/uv'   from UserBehavior
where behavior_type='pv'
group by dates; 
delete from pv_uv_puv where dates is null;-- 有少数空值的话可以删掉（之前改dates的时候生成的新的null）
select * from pv_uv_puv;-- puv稳定在 13 左右，这在电商分析中是一个非常典型的“高粘性”表现
--   留存情况   --
create table retention_rate as -- 储存留存数据
SELECT 
    a.dates AS '基准日期',
    COUNT(DISTINCT a.user_id) AS '当日用户数',
    COUNT(DISTINCT b.user_id) AS '次日留存数',
    CONCAT(ROUND(COUNT(DISTINCT b.user_id) / COUNT(DISTINCT a.user_id) * 100, 2), '%') AS '次日留存率'
FROM 
    (SELECT user_id, dates FROM UserBehavior GROUP BY user_id, dates) a -- 今天的用户快照
LEFT JOIN 
    (SELECT user_id, dates FROM UserBehavior GROUP BY user_id, dates) b -- 明天的用户快照
ON a.user_id = b.user_id 
AND b.dates = DATE_ADD(a.dates, INTERVAL 1 DAY) -- 核心：寻找在“明天”也出现的同一个用户
GROUP BY a.dates;
--   跳失情况   --
select count(1) 
from (
select user_id 
from UserBehavior
group by user_id
having count(behavior_type)=1
) temp;-- 这里算出只来了一次就跑路的用户数量是88
select count(distinct user_id) from UserBehavior;-- 算总的用户数量为987991
-- 不难得出总跳失率是88/987991=0.0089%，但是很明显日均跳失率更有意义，下面计算日均跳失率
SELECT 
    dates, 
    COUNT(user_id) AS bounce_users 
FROM (
    SELECT user_id, dates
    FROM UserBehavior
    GROUP BY user_id, dates
    HAVING COUNT(behavior_type) = 1 -- 在这一天里只干了一件事
) temp
GROUP BY dates;-- 算出每天只点一次的用户数量，接下来关联之前的pv_uv_puv表（有每天的uv)数据
-- 计算日均跳失率，利用关联
SELECT 
    p.dates,
    p.uv AS '当日总UV',
    b.bounce_users AS '当日跳失人数',
    CONCAT(ROUND(b.bounce_users / p.uv * 100, 2), '%') AS '每日跳失率'
FROM pv_uv_puv p  -- puv的那张表记录有每天的uv
JOIN (-- 关联这张记录有每天只点一次的用户数量的表
    SELECT dates, COUNT(user_id) AS bounce_users 
    FROM (
        SELECT user_id, dates FROM UserBehavior
        GROUP BY user_id, dates
        HAVING COUNT(behavior_type) = 1
    ) temp
    GROUP BY dates
) b ON p.dates = b.dates
ORDER BY p.dates;--  可以看到日均跳失率是13%

--      时间序列分析     --
--  创建表存储数据
create table date_hour_behavior(
dates char(10),
hours char(2),
pv int,
cart int,
fav int,
buy int);

insert into  date_hour_behavior
select dates,hours,
count(if(behavior_type='pv',1,null) ),
count(if(behavior_type='cart',1,null)),
count(if(behavior_type='fav',1,null)),
count(if(behavior_type='buy',1,null) )
from UserBehavior
group by dates,hours
order by dates,hours;
select * from date_hour_behavior;--  统计用户一小时内的行为
--    用户转化率分析    --
--  创建表存储数据
create table behavior_user_num(
behavior_type varchar(5),
user_num int);

insert INTO  behavior_user_num
select behavior_type,
count(distinct user_id) as user_num
from UserBehavior
group by behavior_type
order by behavior_type desc;
SELECT * FROM behavior_user_num;





--   rfm模型   --
create table if not exists rfm_model
(user_id int,
frequency int,
recent char(10));

insert into rfm_model
select user_id,count(user_id) as 购买次数,
max(dates) as 最近购买时间
from UserBehavior
where behavior_type='buy'
group by user_id
order by 2 desc,3 desc;
-- 根据用户最近一次消费时间进行打分R值
-- 根据最近购买时间对用户进行分层
alter table rfm_model add column rscore int;
update rfm_model
set rscore = case
when recent = '2017-12-03' then 5
when recent in ('2017-12-01','2017-12-02') then 4
when recent in ('2017-11-29','2017-11-30') then 3
when recent in ('2017-11-27','2017-11-28') then 2
else 1
end;
-- 根据用户购买次数进行打分F值
alter table rfm_model add column fscore int;
update rfm_model
set fscore = case
when frequency between 20 and 1000 then 5
when frequency between 10 and 19 then 4
when frequency between 5 and 9 then 3
when frequency between 2 and 4 then 2
else 1
end;
-- 定义平均值
select avg(fscore) into @f_avg from rfm_model;
select avg(rscore) into @r_avg from rfm_model;
-- 根据平均值进行分组
alter table rfm_model add column class varchar(10);
update rfm_model
set class = case
when fscore>@f_avg and rscore>@r_avg then '价值用户'
when fscore>@f_avg and rscore<@r_avg then '保持用户'
when fscore<@f_avg and rscore>@r_avg then '发展用户'
when fscore<@f_avg and rscore<@r_avg then '挽留用户'
end;
SELECT * FROM UserBehavior LIMIT 5;
select*from rfm_model;



