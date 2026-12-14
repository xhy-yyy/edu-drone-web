#include "Modes.hpp"
#include "M35_Auto1.hpp"
#include "vector3.hpp"
#include "Sensors.hpp"
#include "MeasurementSystem.hpp"
#include "AC_Math.hpp"
#include "Receiver.hpp"
#include "Parameters.hpp"
#include "Commulink.hpp"
#include "ControlSystem.hpp"
#include "NavCmdProcess.hpp"
#include "block_ctrl_dev.hpp"
#include "condition_and_event.hpp"
#include "event_groups.h"
#include "StorageSystem.hpp"
#include "polygon.hpp"
#include "drv_PwmOut.hpp"

extern Process_Task_Ctrl_t Block_Task_Ctrl;
extern float debug_test[30];
extern EventGroupHandle_t polygonEvents;
extern PolygonMode polygonmode;
extern OPEMMVMODE openmvmode;

M35_Auto1::M35_Auto1():Mode_Base( "Auto1", 35 )
{
	
}

ModeResult M35_Auto1::main_func( void* param1, uint32_t param2 )
{
	double freq = 50;
	//setLedMode(LEDMode_Flying1);
	Altitude_Control_Enable();
	Position_Control_Enable();
	uint16_t exit_mode_counter_rs = 0;
	uint16_t exit_mode_counter = 0;
	uint16_t exit_mode_Gcounter = 0;
	uint32_t RollOverProtectCounter = 0;
	
	//读取模式配置
	ModeFuncCfg MFunc_cfg;
	ReadParamGroup( "MFunc", (uint64_t*)&MFunc_cfg, 0 );
	
	//任务模式
	bool RTLMode = false;
	#define change_MissionMode(x) {MissionMode=x; mode_switched = true;}
	bool MissionMode = true;
	bool mode_switched = true;
	uint8_t ModeButtonZone = 255;
	uint8_t MissionButtonZone = 255;
	uint8_t RTLButtonZone = 255;
	bool last_SfRTL = false;
	bool RTLMode_lock = false;
	bool MissionMode_lock = false;
	double maxHeight = 300;
	bool isLaserHeightAbnormal = false;
//	BatteryInfo batInf;
//	getCurrentBatteryInfo(&batInf);
//	if( batInf.totalVoltRaw<3.8 ){
//		sendLedSignal(LEDSignal_Err1);
//		return MR_Err;
//	}	
	
	//当前执行任务的序号
	uint16_t mission_ind = 0;
	//任务状态机
	NavCmdInf navInf;
	init_NavCmdInf(&navInf);
	
	ModeMsg msg;
	ModeMsg temp_msg;
	ModeMsg sdi_msg;
	ModeMsg studio_msg;
	bool rclaning_flag = false;
	uint8_t cMode = 0;
	
	msg.cmd = 0;
	temp_msg.cmd = 0;
	sdi_msg.cmd = 0;
	studio_msg.cmd = 0;
	
	bool inAir = false;
	// 特技翻滚状态机变量（默认0=空闲，仅在收到 0x29 PZStudio_Flip 时激活）
	uint8_t flip_stage = 0;			// 0:空闲 1:弹起拉高 2:角速度满翻 3:提前刹停回平 4:恢复定高悬停 5:飞回空翻前原点
	uint8_t flip_dir = 1;			// 1:后空翻 2:前空翻 3:左空翻 4:右空翻
	double flip_hover_thr = 50.0;
	vector3<double> flip_origin_pos;
	bool flip_origin_valid = false;
	TIME flip_total_time;
	TIME flip_stage_time;
	auto abort_flip_to_safe = [&]() {
		if( flip_stage != 0 )
		{
			flip_stage = 0;
			studio_msg.cmd = 0;
			Attitude_Control_set_FlipMode(false);
			Attitude_Control_set_Target_RollPitch(0, 0);
			Altitude_Control_Enable();
			Position_Control_Enable();
			PZStudio_Ack(PZStudio_Flip, 1);
		}
	};
	// 连续轨迹特技状态机变量（0x2A PZStudio_Stunt，50Hz 闭环位置+速度+加速度前馈跟踪）
	uint8_t stunt_stage = 0;		// 0:空闲 1:连续轨迹跟踪 2:终点平稳收敛
	uint8_t stunt_type = 0;			// 1:绕圆 2:8字 3:波浪 4:螺旋 5:菱形 6:炫彩陀螺秀
	uint8_t stunt_dir = 1;
	double stunt_p1 = 0;
	double stunt_p2 = 0;
	double stunt_duration = 0;
	double stunt_ramp = 0.6;
	double stunt_leg_T = 1.5;
	double stunt_leg_ramp = 0.45;
	double stunt_yaw0 = 0;
	double stunt_sin_yaw = 0;
	double stunt_cos_yaw = 1;
	int8_t stunt_last_led_idx = -1;
	vector3<double> stunt_origin;
	vector3<double> stunt_end_pos;
	TIME stunt_start_time;
	TIME stunt_settle_time;
	auto abort_stunt_to_safe = [&]() {
		PZStudio_ResetVirtualRC();
		if( studio_msg.cmd == 16 )
			studio_msg.cmd = 0;
		if( stunt_stage != 0 )
		{
			stunt_stage = 0;
			if( studio_msg.cmd == 15 )
				studio_msg.cmd = 0;
			Position_Control_set_XYLock();
			Position_Control_set_ZLock();
			Attitude_Control_set_YawLock();
			PZStudio_Ack(PZStudio_Stunt, 1);
		}
	};
	auto eval_c2_profile = [](double t, double T, double tr, double* out_u, double* out_du, double* out_ddu) {
		if( T <= 0.05 ) { *out_u = 1.0; *out_du = 0.0; *out_ddu = 0.0; return; }
		if( tr < 0.05 ) tr = 0.05;
		if( tr > 0.45 * T ) tr = 0.45 * T;
		if( t <= 0.0 ) { *out_u = 0.0; *out_du = 0.0; *out_ddu = 0.0; return; }
		if( t >= T ) { *out_u = 1.0; *out_du = 0.0; *out_ddu = 0.0; return; }
		const double u_dot_max = 1.0 / (T - tr);
		if( t < tr )
		{
			double ph = Pi * t / tr;
			*out_u   = u_dot_max * (0.5 * t - (tr / (2.0 * Pi)) * sin(ph));
			*out_du  = u_dot_max * 0.5 * (1.0 - cos(ph));
			*out_ddu = u_dot_max * (Pi / (2.0 * tr)) * sin(ph);
		}
		else if( t <= T - tr )
		{
			*out_u   = u_dot_max * (t - 0.5 * tr);
			*out_du  = u_dot_max;
			*out_ddu = 0.0;
		}
		else
		{
			double s = T - t;
			double ph = Pi * s / tr;
			*out_u   = 1.0 - u_dot_max * (0.5 * s - (tr / (2.0 * Pi)) * sin(ph));
			*out_du  = u_dot_max * 0.5 * (1.0 - cos(ph));
			*out_ddu = -u_dot_max * (Pi / (2.0 * tr)) * sin(ph);
		}
	};
	while(1)
	{
		os_delay((flip_stage >= 1 && flip_stage <= 3) ? 0.005 : 0.02);
		
		bool inFlight;
		get_is_inFlight(&inFlight);
		if(inAir){
			//降落后自动加锁
			if( inFlight==false )
			{
				Attitude_Control_Disable();
				xEventGroupClearBits(polygonEvents, (1<<0));
				car_stop_all();
				return MR_OK;
			}
	  }
		inAir = inFlight;
		
		if( get_CrashedState() )
		{	//侧翻加锁
			Attitude_Control_Disable();
			xEventGroupClearBits(polygonEvents, (1<<0));
			car_stop_all();
			return MR_Err;
		}
		
		if( is_MSafeCtrl() )
		{	//当前处于安全模式控制
			abort_flip_to_safe();
			abort_stunt_to_safe();
			/*判断退出模式*/
				bool inFlight;
				get_is_inFlight(&inFlight);
				if( inFlight==false )
				{
					Attitude_Control_Disable();
					xEventGroupClearBits(polygonEvents, (1<<0));
					car_stop_all();
					return MR_OK;
				}
				
				setLedManualCtrl(100,0,0,false,0);
				Position_Sensor laser_sensor;
				GetPositionSensor( 15, &laser_sensor );
				if((laser_sensor.data.available) && (laser_sensor.data.position.z<10)){
					Attitude_Control_Disable();
					xEventGroupClearBits(polygonEvents, (1<<0));
					car_stop_all();
					return MR_OK;
				}							
			/*判断退出模式*/
		}
		
		//获取接收机
		Receiver rc;
		getReceiver( &rc, 0, 0.02 );
		
		//获取消息
	  bool msg_available;
		msg_available = ModeReceiveMsg( &msg, 0 );
		if(msg_available == true) {
			if(msg.cmd_type == 1) {
				memcpy((uint8_t *)&sdi_msg, (uint8_t *)&msg, sizeof(ModeMsg));
			} else if(msg.cmd_type == 2) {
				memcpy((uint8_t *)&temp_msg, (uint8_t *)&msg, sizeof(ModeMsg));
			} else if(msg.cmd_type == 3) {
				// 翻滚进行中仅允许 12 号急停指令抢占，避免其他指令覆盖状态机
				if( flip_stage == 0 || msg.cmd == 12 ) {
					if( stunt_stage != 0 && msg.cmd != 15 )
						stunt_stage = 0;
					if( msg.cmd != 16 )
						PZStudio_ResetVirtualRC();
					memcpy((uint8_t *)&studio_msg, (uint8_t *)&msg, sizeof(ModeMsg));
				}
			}
		}
		
		// 大角度侧翻加锁（空中翻滚阶段及 0.30s 缓冲期临时豁免，由 1.40s 硬超时兜底）
		Quaternion quat1;
		get_history_AirframeQuatY(&quat1, 0.1);
		double rollV = quat1.getRoll();
		double pitchV = quat1.getPitch();
		if( flip_stage == 0 && !is_FlipModeActive() && (fabs(rollV) > degree2rad(60.0) || fabs(pitchV) > degree2rad(60.0)) ){
			Attitude_Control_Disable();
			xEventGroupClearBits(polygonEvents, (1<<0));
			car_stop_all();
			return MR_Err;
		}
		
		bool msg_handled = false;
		
		if( rc.available ) {
			static uint8_t count = 0;
			if(rc.data[5] > 90.0f && rclaning_flag == false) {	//降落
				count ++;
				if(count >= 50) {
					count = 0;
					rclaning_flag = true;
					change_MissionMode(1);
				}
			} else {
				count = 0;
			}
			
			
			static uint8_t rc6_count = 0;
			static uint8_t rc6_flip_flag = 0;
			if(rc.data[6] > 90.0f && rc6_count <= 25)
			{
				if(rc6_count == 25)
				{
					if(rc6_flip_flag == 0)
					{
						rc6_flip_flag = 1;
						Aux_PWM_Out(500, 0);
					}
					else
					{
						rc6_flip_flag = 0;
						Aux_PWM_Out(2000, 0);
					}	
				}
				
				rc6_count++;
			}
			else if(rc.data[6] < 10.0f)
			{
				if(rc6_count >= 50)
					rc6_count = 0;
				else if(rc6_count >= 25)
					rc6_count++;
			}
				
			static uint8_t rc7_count = 0;
			static uint8_t rc7_flip_flag = 0;
			if(rc.data[7] > 90.0f && rc7_count <= 25)
			{
				if(rc7_count == 25)
				{
					if(rc7_flip_flag == 0)
					{
						rc7_flip_flag = 1;
						Aux_PWM_Out(500, 1);
					}
					else
					{
						rc7_flip_flag = 0;
						Aux_PWM_Out(2000, 1);
					}	
				}
				
				rc7_count++;
			}
			else if(rc.data[7] < 10.0f)
			{
				if(rc7_count >= 50)
					rc7_count = 0;
				else if(rc7_count >= 25)
					rc7_count++;
			}
		}
		
		if(rclaning_flag == true) {
			abort_flip_to_safe();
			abort_stunt_to_safe();
			Attitude_Control_set_YawLock();
			Position_Control_set_XYLock();
			Position_Control_set_TargetVelocityZ(-80);
			
			Position_Sensor laser_sensor;
			GetPositionSensor( 15, &laser_sensor );
			if((laser_sensor.data.available) && (laser_sensor.data.position.z<10)){
				Attitude_Control_Disable();
				xEventGroupClearBits(polygonEvents, (1<<0));
				car_stop_all();
				return MR_Err;
			}
			continue;
		}
		
		if( rc.available)
		{	//接收机可用更新模式按钮状态
			uint8_t new_ModeButtonZone;
			if( rc.available_channels >= 5 )
				new_ModeButtonZone = get_RcButtonZone( rc.data[4], ModeButtonZone );
			else
				new_ModeButtonZone = 255;
			if( new_ModeButtonZone<=5 && ModeButtonZone<=5 && new_ModeButtonZone!=ModeButtonZone )
			{	//模式按钮改变重置锁定状态
				MissionMode_lock = RTLMode_lock = false;
				last_SfRTL = false;						
			}
			ModeButtonZone = new_ModeButtonZone;
		}
		else
		{	//接收机不可用重置遥控状态
			ModeButtonZone = MissionButtonZone = RTLButtonZone = 255;
		}
	
		bool req_MissionMode = MissionMode;
		bool req_RTLMode = RTLMode;
		if( get_Position_MSStatus()==MS_Ready )		//判断位置控制是否可用
		{
			if( rc.available )
			{	//有定位且接收机可用
				//使用遥控器更新飞行模式
				bool sticks_in_neutral = 
					in_symmetry_range_mid( rc.data[0] , 50 , MFunc_cfg.NeutralZone[0] ) &&
					in_symmetry_range_mid( rc.data[1] , 50 , MFunc_cfg.NeutralZone[0] ) &&
					in_symmetry_range_mid( rc.data[2] , 50 , MFunc_cfg.NeutralZone[0] ) &&
					in_symmetry_range_mid( rc.data[3] , 50 , MFunc_cfg.NeutralZone[0] );
				if( !sticks_in_neutral )
				{	//摇杆没回中不允许自动操作
					req_MissionMode = req_RTLMode = false;
					MissionMode_lock = RTLMode_lock = false;
					MissionButtonZone = RTLButtonZone = 255;
					last_SfRTL = false;
				}
				else
				{	//摇杆回中可执行自动操作	
					
					if(polygonmode.mode != 1) {
					/*判断执行任务*/
						if( MFunc_cfg.MissionBt[0]>=2 && MFunc_cfg.MissionBt[0]<=4 )
						{	//按钮按下执行任务
							if( rc.available_channels >= MFunc_cfg.MissionBt[0]+4 )
							{			
								//获取按钮状态
								double btn_value = rc.data[MFunc_cfg.MissionBt[0]-1+4];
								uint8_t new_MissionButtonZone = get_RcButtonZone( btn_value, MissionButtonZone );		
								if( MissionMode_lock == false )
								{	//没锁定模式时才可进行模式切换
									if( new_MissionButtonZone>=4 )
										req_MissionMode = true;	
									else
										req_MissionMode = false;
								}
								if( MissionButtonZone<=5 && new_MissionButtonZone!=MissionButtonZone )
								{	//按钮状态发生变化
									MissionMode_lock = false;								
								}
								MissionButtonZone = new_MissionButtonZone;
							}
						}
						else if( MFunc_cfg.MissionBt[0]>=12 && MFunc_cfg.MissionBt[0]<=14 )
						{	//按钮变化执行任务
							if( rc.available_channels >= MFunc_cfg.MissionBt[0]-10+4 )
							{
								//获取按钮状态
								double btn_value = rc.data[MFunc_cfg.MissionBt[0]-11+4];
								uint8_t new_MissionButtonZone = get_RcButtonZone( btn_value, MissionButtonZone );
								if( MissionButtonZone<=5 && new_MissionButtonZone!=MissionButtonZone )
								{	//按钮状态发生变化
									MissionMode_lock = false;									
									req_MissionMode = !req_MissionMode;
								}
								MissionButtonZone = new_MissionButtonZone;
							}
						}
						
						if( msg_available && msg.cmd==176 )
						{	//do set mode
							if( (int)msg.params[0] & MAV_MODE_FLAG_CUSTOM_MODE_ENABLED )
							{	//mavlink定义模式
								uint32_t main_mode = msg.params[1];
								uint32_t sub_mode = msg.params[2];
								if( (main_mode==PX4_CUSTOM_MAIN_MODE_AUTO || main_mode==0) && sub_mode==PX4_CUSTOM_SUB_MODE_AUTO_MISSION )
								{	//指令进入任务模式
									req_MissionMode = true;
									//锁定模式防止按钮状态不在当前模式造成马上退出
									MissionMode_lock = true;
									msg_handled = 1;
								}
							}
						}
					
						//模式按钮切换任务模式
						if( MissionMode_lock == false )
						{	//没锁定模式时才可进行模式切换
							if( ModeButtonZone==0 && MFunc_cfg.Bt1AFunc1[0]==22 )
								req_MissionMode = true;
							else if( ModeButtonZone==1 && MFunc_cfg.Bt1AFunc2[0]==22 )
								req_MissionMode = true;
							else if( ModeButtonZone==2 && MFunc_cfg.Bt1AFunc3[0]==22 )
								req_MissionMode = true;
							else if( ModeButtonZone==3 && MFunc_cfg.Bt1AFunc4[0]==22 )
								req_MissionMode = true;
							else if( ModeButtonZone==4 && MFunc_cfg.Bt1AFunc5[0]==22 )
								req_MissionMode = true;
							else if( ModeButtonZone==5 && MFunc_cfg.Bt1AFunc6[0]==22 )
								req_MissionMode = true;
						}
					/*判断执行任务*/
					
					/*判断返航*/
						//失控恢复后继续返航（打杆后退出）
						if( last_SfRTL )
							req_RTLMode = true;
						else if( MFunc_cfg.RTLBt[0]>=2 && MFunc_cfg.RTLBt[0]<=4 )
						{	//按钮按下返航
							if( rc.available_channels >= MFunc_cfg.RTLBt[0]+4 )
							{
								//获取按钮状态
								double btn_value = rc.data[MFunc_cfg.RTLBt[0]-1+4];
								uint8_t new_RTLButtonZone = get_RcButtonZone( btn_value, RTLButtonZone );		
								if( RTLMode_lock == false )
								{	//没锁定模式时才可进行模式切换
									if( new_RTLButtonZone>=4 )
										req_RTLMode = true;	
									else
										req_RTLMode = false;
								}
								if( RTLButtonZone<=5 && new_RTLButtonZone!=RTLButtonZone )
								{	//按钮状态发生变化
									RTLMode_lock = false;								
								}
								RTLButtonZone = new_RTLButtonZone;
							}
						}
						else if( MFunc_cfg.RTLBt[0]>=12 && MFunc_cfg.RTLBt[0]<=14 )
						{	//按钮变化返航
							if( rc.available_channels >= MFunc_cfg.RTLBt[0]-10+4 )
							{
								//获取按钮状态
								double btn_value = rc.data[MFunc_cfg.RTLBt[0]-11+4];
								uint8_t new_RTLButtonZone = get_RcButtonZone( btn_value, RTLButtonZone );	
								if( RTLButtonZone<=5 && new_RTLButtonZone!=RTLButtonZone )
								{	//按钮状态发生变化
									RTLMode_lock = false;									
									req_RTLMode = !RTLMode;
								}
								RTLButtonZone = new_RTLButtonZone;
							}
						}
						
						if( msg_available && msg.cmd==176 )
						{	//do set mode
							if( (int)msg.params[0] & MAV_MODE_FLAG_CUSTOM_MODE_ENABLED )
							{	//mavlink定义模式
								uint32_t main_mode = msg.params[1];
								uint32_t sub_mode = msg.params[2];
								if( (main_mode==PX4_CUSTOM_MAIN_MODE_AUTO || main_mode==0) && sub_mode==PX4_CUSTOM_SUB_MODE_AUTO_RTL )
								{	//指令进入任务模式
									req_RTLMode = true;
									//锁定模式防止按钮状态不在当前模式造成马上退出
									RTLMode_lock = true;
									msg_handled = 1;
								}
								else if( (main_mode==PX4_CUSTOM_MAIN_MODE_AUTO || main_mode==0) && sub_mode==PX4_CUSTOM_SUB_MODE_AUTO_MISSION )
								{	//指令进入任务模式
									req_MissionMode = true;
									req_RTLMode = false;
									msg_handled = 1;
								}
								else if( main_mode==PX4_CUSTOM_MAIN_MODE_POSCTL )
								{	//指令进入定点
									req_RTLMode = false;
									req_MissionMode = false;
									cMode = 0;
									msg_handled = 1;
								}
								else if( main_mode==PX4_CUSTOM_MAIN_MODE_ALTCTL )
								{	//指令进入定高
									req_RTLMode = false;
									req_MissionMode = false;
									cMode = 1;
									msg_handled = 1;
								}
							}
						}
						
						//模式按钮切换返航模式
						if( RTLMode_lock == false )
						{	//没锁定模式时才可进行模式切换
							if( ModeButtonZone==0 && MFunc_cfg.Bt1AFunc1[0]==23 )
								req_RTLMode = true;
							else if( ModeButtonZone==1 && MFunc_cfg.Bt1AFunc2[0]==23 )
								req_RTLMode = true;
							else if( ModeButtonZone==2 && MFunc_cfg.Bt1AFunc3[0]==23 )
								req_RTLMode = true;
							else if( ModeButtonZone==3 && MFunc_cfg.Bt1AFunc4[0]==23 )
								req_RTLMode = true;
							else if( ModeButtonZone==4 && MFunc_cfg.Bt1AFunc5[0]==23 )
								req_RTLMode = true;
							else if( ModeButtonZone==5 && MFunc_cfg.Bt1AFunc6[0]==23 )
								req_RTLMode = true;
						}
					/*判断返航*/
					}
				}
			}
		}
		else
		{	
			//无定位重置模式状态
			MissionMode_lock = RTLMode_lock = false;
			MissionButtonZone = RTLButtonZone = 255;
		}
		
		
		if( req_RTLMode )
		{	//进入返航模式
			RTLMode = true;
			mode_switched = true;
		}
		else
		{
			RTLMode = false;
			if( req_MissionMode )
			{	//进入任务模式
				if( MissionMode==0 )
					change_MissionMode(1);
			}
			else
			{	//退出任务模式
				if( MissionMode!=0 )
					change_MissionMode(0);
			}
		}
		
	
		
		if( RTLMode )
		{	//进入安全模式返航
			abort_flip_to_safe();
			abort_stunt_to_safe();
			enter_MSafe(true);
			if( rc.available==false )
				last_SfRTL = true;
			/*判断退出模式*/
				bool inFlight;
				get_is_inFlight(&inFlight);
				if( inFlight==false )
				{
					Attitude_Control_Disable();
					return MR_OK;
				}
			/*判断退出模式*/
		}
		else if( MissionMode )
		{	//任务模式（翻滚阶段 1~3 需保持位置/定高外环关闭，阶段 4/5 恢复悬停与归位时允许外环开启）
			if( flip_stage == 0 || flip_stage >= 4 )
			{
				Position_Control_Enable();
				bool pos_ena;
				is_Position_Control_Enabled(&pos_ena);
				if( pos_ena == false )		//判断是否是定点,位置控制是否可用
				{	//位置控制器无法打开返回手动模式
					MissionMode = false;
					goto Manual_Mode;
				}
			}
			
			if( mode_switched )
			{	//刚切换到任务模式
				//首先刹车等待
				
				if( rc.available )
				{
					bool sticks_in_neutral = 
						in_symmetry_range_mid( rc.data[0] , 50 , 5 ) &&
						in_symmetry_range_mid( rc.data[1] , 50 , 5 ) &&
						in_symmetry_range_mid( rc.data[2] , 50 , 5 ) &&
						in_symmetry_range_mid( rc.data[3] , 50 , 5 );
					if( !sticks_in_neutral )
					{	//摇杆不在中间返回手动模式
						init_NavCmdInf(&navInf);
						MissionMode = false;
						goto Manual_Mode;
					}
				}
				
				Position_Control_set_XYLock();
				Position_Control_set_ZLock();
				
				//等待刹车完成
				Position_ControlMode alt_mode, pos_mode;
				get_Altitude_ControlMode(&alt_mode);
				get_Position_ControlMode(&pos_mode);
				if( alt_mode==Position_ControlMode_Position && pos_mode==Position_ControlMode_Position )
				{	//刹车完成
					++navInf.counter2;
					//等待1秒再进入任务飞行
					if( navInf.counter2 >= 1*freq )
					{	//进入任务飞行模式
						mode_switched = false;
					}
				}
				else
					navInf.counter2 = 0;
			}
			else
			{	//任务飞行				
				if( rc.available )
				{
					bool sticks_in_neutral = 
						in_symmetry_range_mid( rc.data[0] , 50 , 5 ) &&
						in_symmetry_range_mid( rc.data[1] , 50 , 5 ) &&
						in_symmetry_range_mid( rc.data[2] , 50 , 5 ) &&
						in_symmetry_range_mid( rc.data[3] , 50 , 5 );
					if( !sticks_in_neutral )
					{	//打杆返回手动模式
						init_NavCmdInf(&navInf);
						MissionMode = false;
						temp_msg.cmd = 0;
						vTaskResume(Block_Task_Ctrl.task_handle);
						goto Manual_Mode;
					}
				}
				
				//上报模式状态
				setCurrentFlyMode(AFunc_Mission);
				
				//根据msg.cmd状态判断当前需要执行什么飞行动作
				bool resumeTaskFlag = false;
				
				Position_Sensor ultrasonic_sensor;
				if( GetPositionSensor( 14, &ultrasonic_sensor )) {
					//if(ultrasonic_sensor.data.available){
						set_distance(ultrasonic_sensor.data.position.z);
					//}
				}
				
				static double laser_height_should_hold_value = 0;
				static bool laser_height_should_hold_bool = false;
				static TIME laser_height_hold_time;
				Position_Sensor laser_sensor;
				
				//if(polygonmode.mode == 2) 
				if(1)
				{
					static double homeZ = 0;
					static uint8_t homez_getflag = false;
					if(studio_msg.cmd == 1)
					{
						vector3<double> Position;
						get_Position_Ctrl(&Position);
						
						if(homez_getflag == false)
							homeZ = Position.z;
						
						homez_getflag = true;
					}
					else 
					{
						homez_getflag = false;
					}
					
					static uint8_t openmv_yaw_flag = false;
					static double first_openmv_yaw = 0;
					if(studio_msg.cmd == 7 || studio_msg.cmd == 10)
					{
						if(openmv_yaw_flag == false && sdi_msg.params[0] != -1)
						{
							double angle = sdi_msg.params[4];

							if ((angle >= 0 && angle < 45) || angle >= 315)
								first_openmv_yaw = 0;
							else if (angle >= 45 && angle < 135)
								first_openmv_yaw = 90;
							else if (angle >= 135 && angle < 225)
								first_openmv_yaw = 180;
							else
								first_openmv_yaw = 270;
							
							openmv_yaw_flag = true;
						}
					}
					else 
					{
						first_openmv_yaw = 0;
						openmv_yaw_flag = false;
					}
					
					double logbuf[10];
					logbuf[0] = homeZ;
					logbuf[1] = first_openmv_yaw;
					logbuf[2] = studio_msg.cmd;
					logbuf[3] = studio_msg.params[0];
					logbuf[4] = studio_msg.params[1];
					logbuf[5] = studio_msg.params[2];
					logbuf[6] = studio_msg.params[3];
					logbuf[7] = studio_msg.params[4];
					logbuf[8] = studio_msg.params[5];
					logbuf[9] = studio_msg.params[6];
					SDLog_Msg_DebugVect( "studio_msg", logbuf, 10 );
					
					switch(studio_msg.cmd) 
					{	//电脑控制
						case 1: {		//无人机起飞
							Position_Control_set_XYLock();
							Attitude_Control_set_YawLock();
							double params[7];
							params[0] = 0;
							params[3] = nan("");
							params[4] = 0;	params[5] = 0;
							params[6] = studio_msg.params[0];
							
//							static bool last_inFlight = false;
//							static double homeZ = 0;
//							bool inFlight;
//							static bool last_inFlight = false;
//							get_is_inFlight(&inFlight);
//							if( inFlight != last_inFlight && inFlight == true)
//							{
//								homeZ = laser_sensor.data.position.z;
//								last_inFlight = inFlight;
//							}
							
							bool inFlight;
							get_is_inFlight(&inFlight);
							if(inFlight == true)
							{
								vector3<double> Position;
								get_Position_Ctrl(&Position);
								Position_Sensor laser_sensor;
								if( GetPositionSensor( 15, &laser_sensor )){
									if(laser_sensor.data.available) {
										if(fabs(laser_sensor.data.position.z - (Position.z - homeZ)) > 50){
												// 激光数据与解算高度相差太大,降落
											isLaserHeightAbnormal = true;
										}
									}
								}
							}
							
							if(isLaserHeightAbnormal){
								Attitude_Control_set_YawLock();
								Position_Control_set_XYLock();
								Position_Control_set_TargetVelocityZ(-50);	
								break;	
							}
							
							int16_t res = Process_NavCmd( MAV_CMD_NAV_TAKEOFF, freq, MAV_FRAME_BODY_FLU, params, &navInf );
							if(  NavCmdRs_SuccessOrFault(res))
							{	//起飞完成
//								if( GetPositionSensor( 15, &laser_sensor )){
//									if(laser_sensor.data.available) {
//										double heightDiff = laser_sensor.data.position.z - (studio_msg.params[0] * 100);
//										if(fabs(heightDiff)>3){
//											Position_Control_set_XYLock();
//											Position_Control_set_TargetPositionZ(Position.z-heightDiff,fabs(heightDiff)>10 ? 30 : 8);
//										}else{
//											Position_Control_set_ZLock();
//											studio_msg.cmd = 0;	
//											PZStudio_Ack(PZStudio_TakeOff,1);
//											init_NavCmdInf(&navInf);										
//											break;				
//										}
//									}else{
//										Position_Control_set_XYLock();
//										Position_Control_set_ZLock();
//									}
//								}
//								else
//								{
//									Position_Control_set_XYLock();
//									Position_Control_set_ZLock();
//								}

								Position_Control_set_ZLock();
								Position_Control_set_XYLock();
								studio_msg.cmd = 0;	
								PZStudio_Ack(PZStudio_TakeOff,1);
								init_NavCmdInf(&navInf);										
								break;	
							}
							break;
						}
						case 2: {		//无人机降落					
							Attitude_Control_set_YawLock();
							Position_Control_set_XYLock();
							Position_Control_set_TargetVelocityZ(-studio_msg.params[0]);
							
							Position_Sensor laser_sensor;
							GetPositionSensor( 15, &laser_sensor );
							if((laser_sensor.data.available) && (laser_sensor.data.position.z<6)){
								studio_msg.cmd = 0;
								Attitude_Control_Disable();
								xEventGroupClearBits(polygonEvents, (1<<0));
								car_stop_all();
							//	PZStudio_Ack(PZStudio_Landing,1);
								return MR_Err;
							}
							break;
						}
						case 3: {		//无人机顺时针逆时针旋转
							Position_Control_set_XYLock();
							Position_Control_set_ZLock();
							double yawTrackErr;
							Attitude_Control_get_YawTrackErr(&yawTrackErr);
							if( yawTrackErr < 0.01 ) {
								studio_msg.cmd = 0;
								PZStudio_Ack(PZStudio_Rotate,1);
							}
							break;
						}
						case 4: {		//无人机方向控制	
							//前:03/后:04/左:05/右:06/上:01/下:02
							vector3<double> Position;
							get_Position_Ctrl(&Position);
							Position_Sensor laser_sensor;
							if(studio_msg.params[0] == 1) {	//上升
								Position_Control_set_XYLock();
								if( GetPositionSensor( 15, &laser_sensor )){
									if(laser_sensor.data.available) {
										if(laser_sensor.data.position.z<maxHeight){
											if(studio_msg.params[1]>maxHeight)
												studio_msg.params[1]=maxHeight;
											double heightDiff = laser_sensor.data.position.z-studio_msg.params[1];
											if(fabs(heightDiff)>8){
												Position_Control_set_ZAutoSpeed(studio_msg.params[2], studio_msg.params[2]);
												Position_Control_set_TargetPositionZ(Position.z-heightDiff, 0);
											}else{
												Position_Control_set_ZLock();
												studio_msg.cmd = 0;
												PZStudio_Ack(PZStudio_WayPoint_1,1);
												break;		
											}
										} else {
										  // 限制高度
											Position_Control_set_ZLock();
											studio_msg.cmd = 0;
											PZStudio_Ack(PZStudio_WayPoint_1,1);
											break;											
										}
									}else
										Position_Control_set_ZLock();
								} else {
									Position_Control_set_ZLock();
								}	
							} 
							else if(studio_msg.params[0] == 2) {	//下降
								Position_Control_set_XYLock();
								if( GetPositionSensor( 15, &laser_sensor )){
									if(laser_sensor.data.available) {
										double heightDiff = laser_sensor.data.position.z-(studio_msg.params[1]);
										if(fabs(heightDiff)>8){
											Position_Control_set_ZAutoSpeed(studio_msg.params[2], studio_msg.params[2]);
											Position_Control_set_TargetPositionZ(Position.z-heightDiff, 0);
										}else{
											Position_Control_set_ZLock();
											studio_msg.cmd = 0;
											PZStudio_Ack(PZStudio_WayPoint_1,1);
											break;		
										}
									}else
										Position_Control_set_ZLock();
								}
								else
								{
									Position_Control_set_ZLock();
								}	
							} 
							else {		//前后左右
								double params[7];
								switch((int)studio_msg.params[0]) {
									case 3: {	//前进
										params[0] = 2;
										params[1] = 0;
										params[2] = 0;
										params[3] = 1000;
										params[4] = studio_msg.params[1] / 100;	params[5] = 0;
										params[6] = 0;
										break;
									}
									case 4: {	//后退
										params[0] = 2;
										params[1] = 0;
										params[2] = 0;
										params[3] = 1000;
										params[4] = -studio_msg.params[1] / 100;	params[5] = 0;
										params[6] = 0;
										break;
									}
									case 5: {	//左移
										params[0] = 2;
										params[1] = 0;
										params[2] = 0;
										params[3] = 1000;
										params[4] = 0;	params[5] = studio_msg.params[1] / 100;
										params[6] = 0;
										break;
									}
									case 6: {	//右移
										params[0] = 2;
										params[1] = 0;
										params[2] = 0;
										params[3] = 1000;
										params[4] = 0;	params[5] = -studio_msg.params[1] / 100;
										params[6] = 0;
										break;
									}
								}
								
								Position_Control_set_XYAutoSpeed(studio_msg.params[2]);
								Position_Control_set_XYZAutoSpeed(studio_msg.params[2]);
								int16_t res = Process_NavCmd( MAV_CMD_NAV_WAYPOINT, freq, MAV_FRAME_BODY_FLU, params, &navInf );
								if( NavCmdRs_SuccessOrFault(res) ) {	//飞直线完成
									init_NavCmdInf(&navInf);
									studio_msg.cmd = 0;
									PZStudio_Ack(PZStudio_WayPoint_1,1);
								}
							}
							break;
						}
						case 5: {		//无人机飞航点	
							double params[7];
							params[0] = 0.2;
							params[1] = 0;
							params[2] = 0;
							params[3] = 1000;
							params[4] = 0;
							params[5] = 0;
							params[6] = 0;
							
							if(studio_msg.params[1] == 1) {		//前进
								params[4] = studio_msg.params[2] / 100;	
							} else if(studio_msg.params[1] == 2) {		//后退
								params[4] = -studio_msg.params[2] / 100;	
							}
							
							if(studio_msg.params[3] == 1) {		//左移
								params[5] = studio_msg.params[4] / 100;	
							} else if(studio_msg.params[3] == 2) {		//右移
								params[5] = -studio_msg.params[4] / 100;	
							}
							
							if(studio_msg.params[5] == 1) {		//上升
								params[6] = studio_msg.params[6] / 100;	
							} else if(studio_msg.params[5] == 2) {		//下降
								params[6] = -studio_msg.params[6] / 100;	
							}
							
							vector3<double> Position;
							get_Position_Ctrl(&Position);
							Position_Sensor laser_sensor;
							
							if( GetPositionSensor( 15, &laser_sensor )){
								if(laser_sensor.data.available) {
									if(laser_sensor.data.position.z > maxHeight) {		//限制高度
										Position_Control_set_ZLock();
										studio_msg.cmd = 0;
										PZStudio_Ack(PZStudio_WayPoint_2,1);
										break;
									}
								}	
							}
							
							
							Position_Control_set_XYAutoSpeed(studio_msg.params[0]);
							Position_Control_set_XYZAutoSpeed(studio_msg.params[0]);
							int16_t res = Process_NavCmd( MAV_CMD_NAV_WAYPOINT, freq, MAV_FRAME_BODY_FLU, params, &navInf );
							if( NavCmdRs_SuccessOrFault(res) ) {	//飞直线完成
								init_NavCmdInf(&navInf);
								studio_msg.cmd = 0;
								PZStudio_Ack(PZStudio_WayPoint_2,1);
							}
							break;
						}
						case 6: {		//无人机速度飞行
							static uint32_t time_count;
							
							if(studio_msg.params[1] == 0x35) {		//上升
								vector3<double> Position;
								get_Position_Ctrl(&Position);
								Position_Sensor laser_sensor;
								
								Attitude_Control_set_YawLock();
								Position_Control_set_XYLock();
								
								if( GetPositionSensor( 15, &laser_sensor )){
									if(laser_sensor.data.available) {
										if(laser_sensor.data.position.z<maxHeight){
												Position_Control_set_TargetVelocityZ(studio_msg.params[0]);
										} else {		//限制高度
											Position_Control_set_ZLock();
											time_count = 0;
											studio_msg.cmd = 0;
											PZStudio_Ack(PZStudio_WayPoint_3,1);
										}
									}	
								}
								time_count++;
								
								if(studio_msg.params[2] <= 2) {
									Position_Control_set_ZLock();
									time_count = 0;
									studio_msg.cmd = 0;
									PZStudio_Ack(PZStudio_WayPoint_3,1);
								} else if(time_count >= (studio_msg.params[2] / 2)) {
									Position_Control_set_ZLock();
									time_count = 0;
									studio_msg.cmd = 0;
									PZStudio_Ack(PZStudio_WayPoint_3,1);
								}
							} 
							else if(studio_msg.params[1] == 0x36) {		//下降
								Attitude_Control_set_YawLock();
								Position_Control_set_XYLock();
								Position_Control_set_TargetVelocityZ(-studio_msg.params[0]);
								time_count++;
								if(studio_msg.params[2] <= 2) {
									Position_Control_set_ZLock();
									time_count = 0;
									studio_msg.cmd = 0;
									PZStudio_Ack(PZStudio_WayPoint_3,1);
								} else if(time_count >= (studio_msg.params[2] / 2)) {
									Position_Control_set_ZLock();
									time_count = 0;
									studio_msg.cmd = 0;
									PZStudio_Ack(PZStudio_WayPoint_3,1);
								}
							} 
							else {
								double params[7];
								switch((int)studio_msg.params[1]) {
									case 0x31: {	//前进
										params[0] = 2;
										params[1] = 0;
										params[2] = 0;
										params[3] = 1000;
										params[4] = 1000;	params[5] = 0;
										params[6] = 0;
										break;
									}
									case 0x32: {	//后退
										params[0] = 2;
										params[1] = 0;
										params[2] = 0;
										params[3] = 1000;
										params[4] = -1000;	params[5] = 0;
										params[6] = 0;
										break;
									}
									case 0x33: {	//左移
										params[0] = 2;
										params[1] = 0;
										params[2] = 0;
										params[3] = 1000;
										params[4] = 0;	params[5] = 1000;
										params[6] = 0;
										break;
									}
									case 0x34: {	//右移
										params[0] = 2;
										params[1] = 0;
										params[2] = 0;
										params[3] = 1000;
										params[4] = 0;	params[5] = -1000;
										params[6] = 0;
										break;
									}
								}
								
								Position_Control_set_XYAutoSpeed(studio_msg.params[0]);
								Position_Control_set_XYZAutoSpeed(studio_msg.params[0]);
								int16_t res = Process_NavCmd( MAV_CMD_NAV_WAYPOINT, freq, MAV_FRAME_BODY_FLU, params, &navInf );
								time_count++;
								if(studio_msg.params[2] <= 2) {
									Position_Control_set_ZLock();
									Position_Control_set_XYLock();
									Attitude_Control_set_YawLock();
									time_count = 0;
									studio_msg.cmd = 0;
									PZStudio_Ack(PZStudio_WayPoint_3,1);
								} else if(time_count >= (studio_msg.params[2] / 2)) {
									Position_Control_set_ZLock();
									Position_Control_set_XYLock();
									Attitude_Control_set_YawLock();
									time_count = 0;
									studio_msg.cmd = 0;
									PZStudio_Ack(PZStudio_WayPoint_3,1);
								}
							}
							break;
						}
						case 7: {		//定位当前二维码
							Quaternion quat;
							get_history_AirframeQuatY(&quat, 0.1);
							double roll = quat.getRoll();
							double pitch = quat.getPitch();
							double height = sdi_msg.params[3];
							
							//读取模式配置
							ModeFuncCfg MFunc_cfg;
							ReadParamGroup( "MFunc", (uint64_t*)&MFunc_cfg, 0 );	
							
							//倾角补偿
							double fix_y = -1*MFunc_cfg.openmv_compensation_ratio[0]*(height * tan((roll)));
							double fix_x = MFunc_cfg.openmv_compensation_ratio[0]*(height * tan((pitch)));
							
							double err_x = sdi_msg.params[2] + MFunc_cfg.openmv_offset_y_100[0];
							double err_y = -(sdi_msg.params[1] + MFunc_cfg.openmv_offset_x_100[0]);
							
							static double last_error_x,last_error_y;
							Position_Control_set_ZLock();
							
							static TIME AtageTimeout;
							static bool yaw_first_lock = false;
							static int comfirm_position_lock_count = 0;
							
							vector3<double> Position;
							get_Position_Ctrl(&Position);
							Position_Sensor laser_sensor;
							
							static uint8_t first_flag = 0;
							if(first_flag == 0) {
								AtageTimeout = TIME::now();
								first_flag = 1;
							}
							
//							if(AtageTimeout.get_pass_time() > 5) {		//超时
//								Position_Control_set_XYLock();
//								Position_Control_set_ZLock();
//								Attitude_Control_set_YawLock();
//								studio_msg.cmd = 0;
//								PZStudio_AckFindAtage(0xff);
//								first_flag = 0;
//								yaw_first_lock = false;
//								comfirm_position_lock_count = 0;
//							}
							
							if(sdi_msg.params[0] != -1)
							{
								double temp_yaw = sdi_msg.params[4];
								//static bool yaw_first_lock = false;
								static double errorSumX = 0, errorSumY = 0;
								//if( (temp_yaw >= 3.0f && temp_yaw <= 357.0f && !yaw_first_lock) || (temp_yaw >= 3.0f && temp_yaw <= 357.0f )) 
								if((temp_yaw >= 3.0f && temp_yaw <= 357.0f && first_openmv_yaw == 0) || 
									((temp_yaw >= 93.0f || temp_yaw <= 87.0f) && first_openmv_yaw == 90) ||
									((temp_yaw >= 183.0f || temp_yaw <= 177.0f) && first_openmv_yaw == 180) ||
									((temp_yaw >= 273.0f || temp_yaw <= 267.0f) && first_openmv_yaw == 270))
								{
									Position_Control_set_XYLock();
									
									// 计算目标与当前角度差值
									float target = first_openmv_yaw;
									float error = fmodf(target - temp_yaw + 360.0f, 360.0f);
									
//									debug_test[13] = first_openmv_yaw;
//									debug_test[14] = temp_yaw;
//									debug_test[15] = error;
									
									// 确定旋转方向
									if (error > 180.0f)
										Attitude_Control_set_Target_YawRate(degree2rad(15.0f)); 
									else
										Attitude_Control_set_Target_YawRate(degree2rad(-15.0f));  
									
//									if(temp_yaw < ((int)(first_openmv_yaw + 180) % 360))
//										Attitude_Control_set_Target_YawRate(degree2rad(15.0f));
//									else 
//										Attitude_Control_set_Target_YawRate(degree2rad(-15.0f));
									
//									if( (temp_yaw < 3.5f && temp_yaw > 356.5f) )
//										yaw_first_lock = true;
//									else
//										yaw_first_lock = false;
									
									
									last_error_x = err_x - fix_x;
									last_error_y = err_y - fix_y;
								} 
								else 
								{
									Attitude_Control_set_YawLock();
									double x_offset = 0.0;
									static int comfirm_position_lock_count = 0;
									double error_x = err_x - fix_x;
									double error_y = err_y - fix_y;
									double openmv_error_threshold = MFunc_cfg.openmv_error_threshold[0];
									if((fabs(error_x) > openmv_error_threshold) || (fabs(error_y) > openmv_error_threshold)) 
									{
										errorSumX += (0.05 * error_x);
										if(fabs(errorSumX)>=20)
											errorSumX = errorSumX>0 ? 20 : -20;
										
										errorSumY += (0.05 * error_y);
										if(fabs(errorSumY)>=20)
											errorSumY = errorSumY>0 ? 20 : -20;
										
										double ouputX = MFunc_cfg.openmv_lock_p[0] * error_x + 0*(error_x - last_error_x) + (1) * errorSumX;
										double ouputY = MFunc_cfg.openmv_lock_p[0] * error_y + 0*(error_y - last_error_y) + (1) * errorSumY;
										
//										debug_test[13] = error_x;
//										debug_test[14] = error_y;
//										debug_test[15]++;	

										last_error_x = error_x;
										last_error_y = error_y;
										
										vector2<double> vel( ouputX, ouputY );
										//vel.constrain(100);
										float angleLimit = MFunc_cfg.openmv_lock_angle_limit[0];
										Position_Control_set_TargetVelocityBodyHeadingXY_AngleLimit(
											vel.x, vel.y, 
											angleLimit, angleLimit);
										comfirm_position_lock_count=0;
									//	setLedManualCtrl(100, 0, 0, false, 0 );
									} 
									else 
									{
										debug_test[15]--;	
										comfirm_position_lock_count++;
										if(comfirm_position_lock_count>=3)
										{
											Position_Control_set_XYLock();
											Position_Control_set_ZLock();
											Attitude_Control_set_YawLock();
											studio_msg.cmd = 0;
											first_flag = 0;
											PZStudio_AckFindAtage(0);
											yaw_first_lock = false;
											comfirm_position_lock_count = 0;
											
											errorSumX = 0;
											errorSumY = 0;
											last_error_x=0;
											last_error_y=0;
										}
										else
										{
							//				setLedManualCtrl(0, 0, 100, false, 0 );
											Attitude_Control_set_YawLock();
											Position_Control_set_ZLock();
											Position_Control_set_XYLock();
										}
									}
								}
							} 
							else 
							{
								Attitude_Control_set_YawLock();
								Position_Control_set_XYLock();
								Position_Control_set_ZLock();
							}
							break;
						}
						case 8: {		//无人机巡线
							Position_Control_set_ZLock();
							
							if(sdi_msg.params[0] == 1) {
								//逆时针为正角度误差（度）
								double angle_err = -msg.params[4];
								double angle_err_rad = degree2rad(angle_err);
								//距离误差向左为正（无单位）
								double pos_err = -msg.params[1];
								//修正偏航头朝直线
								Attitude_Control_set_Target_YawRate( degree2rad(constrain( angle_err, 10.0 ) ));
								//Position_Control_set_XYLock();
								
								if(fabs(angle_err)<2.5){
									//Attitude_Control_set_YawLock();
									//求巡线压线修正速度
									float ratio = 1;
									Position_Sensor laser_sensor;
									GetPositionSensor( 15, &laser_sensor );
									if((laser_sensor.data.available)){
										if(laser_sensor.data.position.z>50)
											ratio = 0.6;
										else
											ratio = 1.0;
									}
									
									vector2<double> d_vel;
									d_vel.y = pos_err*cos(angle_err_rad);
									d_vel.x = pos_err*sin(-angle_err_rad);
									d_vel *= ratio;
									d_vel.constrain(15);
									//求巡线前向速度
									vector2<double> f_vel;
									f_vel.y = sin(angle_err_rad);
									f_vel.x = cos(angle_err_rad);
									f_vel *= constrain( ( 15 - fabs(angle_err) ), 3.0, 12.0 );
									Position_Control_set_TargetVelocityBodyHeadingXY_AngleLimit( d_vel.x+f_vel.x, d_vel.y+f_vel.y , 0.05, 0.05);
								}
							}
							else {
								Position_Control_set_XYLock();
								Attitude_Control_set_YawLock();
							}
							break;
						}
						case 9: {		//飞向特定二维码
							
							PZStudio_Ack(PZStudio_FlyAtage,1);
							break;
						}
						case 10: {	//无人机定位二维码降落
							Quaternion quat;
							get_history_AirframeQuatY(&quat, 0.1);
							double roll = quat.getRoll();
							double pitch = quat.getPitch();
							double height = sdi_msg.params[3];
							
							//读取模式配置
							ModeFuncCfg MFunc_cfg;
							ReadParamGroup( "MFunc", (uint64_t*)&MFunc_cfg, 0 );	
							
							//倾角补偿
							double fix_y = -1*MFunc_cfg.openmv_compensation_ratio[0]*(height * tan((roll)));
							double fix_x = MFunc_cfg.openmv_compensation_ratio[0]*(height * tan((pitch)));
							double err_x = sdi_msg.params[2] + MFunc_cfg.openmv_offset_y_100[0];
							double err_y = -(sdi_msg.params[1] + MFunc_cfg.openmv_offset_x_100[0]);
							
							Position_Sensor laser_sensor;
							GetPositionSensor( 15, &laser_sensor );
							if(sdi_msg.params[0] != -1/*== MFunc_cfg.openmv_atage_id[0]*/ && laser_sensor.data.available && laser_sensor.data.position.z>50) 
							{// 有二维码信息则边降边调整
								double temp_yaw = sdi_msg.params[4];	
								//if(temp_yaw >= 4.0f && temp_yaw <= 356.0f) 
								if((temp_yaw >= 3.0f && temp_yaw <= 357.0f && first_openmv_yaw == 0) || 
									((temp_yaw >= 93.0f || temp_yaw <= 87.0f) && first_openmv_yaw == 90) ||
									((temp_yaw >= 183.0f || temp_yaw <= 177.0f) && first_openmv_yaw == 180) ||
									((temp_yaw >= 273.0f || temp_yaw <= 267.0f) && first_openmv_yaw == 270))
								{
									Position_Control_set_XYLock();
									Position_Control_set_ZLock();
									
									// 计算目标与当前角度差值
									float target = first_openmv_yaw;
									float error = fmodf(target - temp_yaw + 360.0f, 360.0f);
									
//									debug_test[13] = first_openmv_yaw;
//									debug_test[14] = temp_yaw;
//									debug_test[15] = error;
									
									// 确定旋转方向
									if (error > 180.0f)
										Attitude_Control_set_Target_YawRate(degree2rad(15.0f)); 
									else
										Attitude_Control_set_Target_YawRate(degree2rad(-15.0f));  
								} 
								else if((fabs(err_x - fix_x) > 0.3f) || (fabs(err_y - fix_y) > 0.3f)) 
								{
									vector2<double> vel( (err_x - fix_x) * MFunc_cfg.openmv_lock_p[0], (err_y - fix_y) * MFunc_cfg.openmv_lock_p[0] );
									//vel.constrain(20);
									float angleLimit = MFunc_cfg.openmv_lock_angle_limit[0];
									Position_Control_set_TargetVelocityBodyHeadingXY_AngleLimit(
										vel.x, vel.y, 
										0.15, 0.15);							
									Attitude_Control_set_YawLock();
									Position_Control_set_TargetVelocityZ(-20);
								} 
								else 
								{
									Attitude_Control_set_YawLock();
									Position_Control_set_XYLock();
									Position_Control_set_TargetVelocityZ(-40);								
								}
							}
							else 
							{// 没有二维码信息或者高度低则快速降落
								Attitude_Control_set_YawLock();
								Position_Control_set_XYLock();
								Position_Control_set_TargetVelocityZ(-80);
								if((laser_sensor.data.available) && (laser_sensor.data.position.z<6)){
									Attitude_Control_Disable();
									xEventGroupClearBits(polygonEvents, (1<<0));
									car_stop_all();
									return MR_Err;
								}
							}	
							break;
						}
						case 11: {	//二维码偏移校准
							static uint8_t count = 0;
							static float sum_x = 0, sum_y = 0;
							
							if(count < 50) {		//等待1s
								count ++;
							} else if (count < 70) {		//取20个有效结果
								if(sdi_msg.params[0] == 4) {
									count ++;
									sum_x += sdi_msg.params[1];
									sum_y += sdi_msg.params[2];
								}
							} else {
								sum_x /= 20.0;
								sum_y /= 20.0;
								uint64_t sumX = *(uint64_t*)&sum_x;
								uint64_t sumY = *(uint64_t*)&sum_y;
								UpdateParam( "mv_offset_x_100", sumX);
								UpdateParam( "mv_offset_y_100", sumY);
								
								count = 0;
								sum_x = 0;
								sum_y = 0;
								studio_msg.cmd = 0;
								PZStudio_Ack(PZStudio_AtageOffset,1);
							}
							break;
						}
						case 12: {	//电机上锁
								flip_stage = 0;
								Attitude_Control_set_FlipMode(false);
								Attitude_Control_Disable();
								xEventGroupClearBits(polygonEvents, (1<<0));
								car_stop_all();
							return MR_Err;
						}
						case 13: {		//定点当前位置高度	
							vector3<double> Position;
							get_Position_Ctrl(&Position);
							Position_Sensor laser_sensor;
							Position_Control_set_XYLock();
							Attitude_Control_set_YawLock();
							
							if( GetPositionSensor( 15, &laser_sensor ))
							{
								if(laser_sensor.data.available) 
								{
									if(laser_sensor.data.position.z<maxHeight)
									{
										if(temp_msg.params[0]>maxHeight)
											temp_msg.params[0]=maxHeight;
										double heightDiff = laser_sensor.data.position.z-studio_msg.params[0];
										
										if(fabs(heightDiff)>4)
										{
										//	Position_Control_set_TargetPositionZ(Position.z-heightDiff, fabs(heightDiff)>10 ? 30 : 8);
											if( heightDiff > 0 )
											{
												Position_Control_set_TargetVelocityZ(-15);
											}
											else 
											{
												Position_Control_set_TargetVelocityZ(15);
											}
										}
										else
										{
											Position_Control_set_ZLock();
											studio_msg.cmd = 0;
											PZStudio_Ack(PZStudio_Goto_Altitude,1);
											break;		
										}
									}
									else
									{
									  // 限制高度
										Position_Control_set_ZLock();
										studio_msg.cmd = 0;
										PZStudio_Ack(PZStudio_Goto_Altitude,1);
										break;											
									}
								}
								else
								{
									Position_Control_set_ZLock();
								}
							}
							else
							{
								Position_Control_set_ZLock();
							}	
							break;
						}
						case 14: {		//空中翻滚（0x29 PZStudio_Flip，默认 1=后空翻 / 2=前空翻 / 3=左空翻 / 4=右空翻）
							// =========================================================================
							// 轻量化空心杯/微型四轴后空翻核心调参区（v3 抗掉高优化版：强弹起拉高 + 1220°/s快翻 + 深倒扣极低油门 + 闭环止坠强托）
							// =========================================================================
							const double FLIP_BOOST_TIME_S    = 0.34;               // 阶段1：强力弹起拉高时间 (s)，为倒扣抛物线攒足上升初速度
							const double FLIP_BOOST_VELZ_CMS  = 250.0;              // 阶段1：提前切入翻滚的上升速度阈值 (cm/s)
							const double FLIP_BOOST_THR_ADD   = 46.0;               // 阶段1：相对悬停油门的弹起增量 (%)
							const double FLIP_SPIN_THR_MID    = 26.0;               // 阶段2侧立过渡段(70°~100° / 260°~290°)：中等油门维持翻滚力矩 (%)
							const double FLIP_SPIN_THR_INV    = 8.0;                // 阶段2深倒扣段(100°~260°)：极低油门最大限度减少向下推力 (%)
							const double FLIP_RATE_RAD_S      = degree2rad(1220.0); // 阶段2：提高翻滚角速度缩短倒扣滞空时间，显著降低自由落体掉高
							const double FLIP_BRAKE_ANGLE_RAD = degree2rad(288.0);  // 阶段2->3：越过180°奇异点后切回角度环刹停回平
							const double FLIP_SPIN_MAX_S      = 0.60;               // 阶段2：满翻阶段超时保护 (s)
							const double FLIP_RECOVER_THR_ADD = 44.0;               // 阶段3：翻正后提前强力补油门彻底刹住下坠速度 (%)
							const double FLIP_RECOVER_MAX_S   = 0.45;               // 阶段3：回平+止坠阶段超时保护 (s)
							const double FLIP_HOLD_TIME_S     = 0.28;               // 阶段4：恢复定高悬停稳机时间 (s)
							const double FLIP_RETURN_MAX_S    = 2.80;               // 阶段5：自动飞回空翻前坐标点超时保护 (s)
							const double FLIP_HARD_TIMEOUT_S  = 1.45;               // 翻滚动作硬超时兜底 (s)

							// 硬超时安全兜底：翻滚阶段 1~3 超过 1.45s 立即退出翻滚恢复自稳与保护
							if( flip_stage >= 1 && flip_stage <= 3 && flip_total_time.get_pass_time() > FLIP_HARD_TIMEOUT_S )
							{
								Attitude_Control_set_FlipMode(false);
								Attitude_Control_set_Target_RollPitch(0, 0);
								Altitude_Control_Enable();
								Position_Control_Enable();
								Position_Control_set_ZLock();
								Position_Control_set_XYLock();
								Attitude_Control_set_YawLock();
								flip_stage = 4;
								flip_stage_time = TIME::now();
								break;
							}

							switch( flip_stage )
							{
								case 0: {	// 阶段 0：确认已在空中后立即断开位置/定高外环进入弹起翻滚
									bool curInFlight = false;
									get_is_inFlight(&curInFlight);
									if( !curInFlight )
									{	// 未起飞时不翻滚，直接回执结束
										studio_msg.cmd = 0;
										PZStudio_Ack(PZStudio_Flip, 1);
										break;
									}

									flip_dir = (uint8_t)studio_msg.params[0];
									if( flip_dir < 1 || flip_dir > 4 ) flip_dir = 1;

									double thr_est = 50.0;
									if( get_hover_throttle(&thr_est, 0.05) && thr_est > 15.0 && thr_est < 75.0 )
										flip_hover_thr = thr_est;
									else
										flip_hover_thr = 50.0;

									// 记录空翻前的三维悬停点坐标（用于阶段 3 防过冲与阶段 5 翻完自动归位）
									flip_origin_pos.zero();
									flip_origin_valid = get_Position_Ctrl(&flip_origin_pos, 0.02);

									// 置位翻滚豁免、关闭位置/高度外环、锁住当前航向
									Attitude_Control_set_FlipMode(true);
									Position_Control_Disable();
									Altitude_Control_Disable();
									Attitude_Control_set_YawLock();
									Attitude_Control_set_Target_RollPitch(0, 0);

									flip_total_time = TIME::now();
									flip_stage_time = TIME::now();
									flip_stage = 1;
									break;
								}
								case 1: {	// 阶段 1：水平强力弹起拉高，积累足够向上初速度使倒扣最高点落在抛物线顶点（带顶棚防撞保护）
									double boost_thr = constrain( flip_hover_thr + FLIP_BOOST_THR_ADD, 84.0, 99.0 );
									Attitude_Control_set_Target_RollPitch(0, 0);
									Attitude_Control_set_YawLock();
									Attitude_Control_set_Throttle(boost_thr);

									vector3<double> velENU;
									bool vel_ok = get_VelocityENU_Ctrl(&velENU, 0.02);
									bool near_ceiling = false;
									Position_Sensor boost_laser;
									if( GetPositionSensor( 15, &boost_laser ) && boost_laser.data.available && boost_laser.data.position.z >= maxHeight - 55.0 )
										near_ceiling = true;
									if( near_ceiling || flip_stage_time.get_pass_time() >= FLIP_BOOST_TIME_S || (vel_ok && velENU.z >= FLIP_BOOST_VELZ_CMS) )
									{
										flip_stage = 2;
										flip_stage_time = TIME::now();
									}
									break;
								}
								case 2: {	// 阶段 2：三段式油门分配（正立保升力 + 侧立给力矩 + 深倒扣极低油门），机体系纯陀螺 1220°/s 高速翻过 180°
									// ACFly 机体系：+X前 +Y左 +Z上（右手定则：-ωy=抬头后空翻，+ωy=低头前空翻，-ωx=左翻，+ωx=右翻）
									double target_roll_rate = 0;
									double target_pitch_rate = 0;
									if( flip_dir == 1 )      target_pitch_rate = -FLIP_RATE_RAD_S; // 后空翻
									else if( flip_dir == 2 ) target_pitch_rate =  FLIP_RATE_RAD_S; // 前空翻
									else if( flip_dir == 3 ) target_roll_rate  = -FLIP_RATE_RAD_S; // 左空翻
									else                     target_roll_rate  =  FLIP_RATE_RAD_S; // 右空翻

									Quaternion spinQ;
									get_AirframeY_quat(&spinQ, 0.02);
									double spin_cos = spinQ.get_lean_angle_cosin();
									double spin_thr;
									if( spin_cos > 0.35 )
										spin_thr = constrain( flip_hover_thr + 12.0, 58.0, 74.0 ); // 正立段继续提供向上升力同时保留充足力矩余量
									else if( spin_cos >= -0.15 )
										spin_thr = FLIP_SPIN_THR_MID;
									else
										spin_thr = FLIP_SPIN_THR_INV; // 深倒扣段 8% 极低油门，减少向下推力
									Attitude_Control_set_Throttle(spin_thr);
									Attitude_Control_set_YawLock();
									Attitude_Control_set_Target_RollPitchRate(target_roll_rate, target_pitch_rate);

									double accum_rad = 0;
									Attitude_Control_get_FlipProgress(&accum_rad, 0.02);
									if( accum_rad >= FLIP_BRAKE_ANGLE_RAD || flip_stage_time.get_pass_time() >= FLIP_SPIN_MAX_S )
									{
										// 切回角度环刹停回平
										Attitude_Control_set_Target_RollPitch(0, 0);
										flip_stage = 3;
										flip_stage_time = TIME::now();
									}
									break;
								}
								case 3: {	// 阶段 3：反向刹停回平 + 提前强力托举止坠（确认下坠速度刹住后再交给定高外环，防止软刹车二次掉高）
									Attitude_Control_set_Target_RollPitch(0, 0);
									Attitude_Control_set_YawLock();

									Quaternion curQ;
									get_AirframeY_quat(&curQ, 0.02);
									double lean_cos = curQ.get_lean_angle_cosin();

									vector3<double> curVel;
									vector3<double> curPos;
									bool vel_ok = get_VelocityENU_Ctrl(&curVel, 0.02);
									bool pos_ok = get_Position_Ctrl(&curPos, 0.02);
									bool above_origin = pos_ok && flip_origin_valid && (curPos.z >= flip_origin_pos.z + 10.0);
									bool rising_fast  = vel_ok && (curVel.z >= 25.0);

									// 机身转正（倾角 < ~72°, lean_cos > 0.30）后立刻拉起强补油门刹住下坠；若已高于原高度或已在上升则降回悬停油门防冲顶
									double catch_thr;
									if( lean_cos > 0.30 )
									{
										if( above_origin || rising_fast )
											catch_thr = flip_hover_thr;
										else
											catch_thr = constrain( flip_hover_thr + FLIP_RECOVER_THR_ADD, 80.0, 99.0 );
									}
									else
									{
										catch_thr = FLIP_SPIN_THR_INV;
									}
									Attitude_Control_set_Throttle(catch_thr);

									vector3<double> curRate;
									get_AngularRate_Ctrl(&curRate, 0.02);
									double rp_rate = safe_sqrt( curRate.x * curRate.x + curRate.y * curRate.y );
									bool upright = (lean_cos > 0.90) && (rp_rate < degree2rad(100.0)); // 倾角 < ~25° 且角速度已刹住
									// 必须姿态回正且下坠速度已刹住 (vz >= -12cm/s 或已高于起翻点) 才退出强托阶段
									bool z_arrested = (!vel_ok) || (curVel.z >= -12.0) || above_origin;

									if( (upright && z_arrested) || flip_stage_time.get_pass_time() >= FLIP_RECOVER_MAX_S )
									{
										Attitude_Control_set_FlipMode(false);
										Altitude_Control_Enable();
										Position_Control_Enable();
										Position_Control_set_ZLock();
										Position_Control_set_XYLock();
										Attitude_Control_set_YawLock();
										flip_stage = 4;
										flip_stage_time = TIME::now();
									}
									break;
								}
								case 4: {	// 阶段 4：先稳住当前悬停（等 0.30s 光流/激光缓冲结束），再自动飞回空翻前原点
									Position_Control_set_ZLock();
									Position_Control_set_XYLock();
									Attitude_Control_set_YawLock();

									if( flip_stage_time.get_pass_time() >= FLIP_HOLD_TIME_S )
									{
										vector3<double> cur_pos;
										bool return_started = false;
										if( flip_origin_valid && get_Position_Ctrl(&cur_pos, 0.02) )
										{
											double dx = flip_origin_pos.x - cur_pos.x;
											double dy = flip_origin_pos.y - cur_pos.y;
											double dz = flip_origin_pos.z - cur_pos.z;
											double dxy = safe_sqrt(dx * dx + dy * dy);
											// 安全限幅：水平单次归位不超过 120cm，垂直不超过 [-50, +150]cm，避免光流短暂遮挡引发远距离乱飞
											if( dxy > 120.0 )
											{
												double s = 120.0 / dxy;
												dx *= s;
												dy *= s;
												dxy = 120.0;
											}
											dz = constrain(dz, -50.0, 150.0);
											double target_x = cur_pos.x + dx;
											double target_y = cur_pos.y + dy;
											double target_z = cur_pos.z + dz;
											if( target_z < 25.0 ) target_z = 25.0;

											if( dxy > 6.0 || fabs(dz) > 6.0 )
											{
												if( Position_Control_set_TargetPositionXYZ(target_x, target_y, target_z, 55.0) )
													return_started = true;
												else if( Position_Control_set_TargetPositionZ(target_z, 45.0) )
													return_started = true;
											}
										}
										if( return_started )
										{
											flip_stage = 5;
											flip_stage_time = TIME::now();
										}
										else
										{
											flip_stage = 0;
											studio_msg.cmd = 0;
											PZStudio_Ack(PZStudio_Flip, 1);
										}
									}
									break;
								}
								case 5: {	// 阶段 5：自动飞回空翻前 (X, Y, Z) 原点，到位或超时后锁点完成
									Attitude_Control_set_YawLock();
									Position_ControlMode alt_mode = Position_ControlMode_Null;
									Position_ControlMode pos_mode = Position_ControlMode_Null;
									get_Altitude_ControlMode(&alt_mode, 0.02);
									get_Position_ControlMode(&pos_mode, 0, 0, 0.02);

									bool arrived = (flip_stage_time.get_pass_time() >= 0.10) &&
									               (alt_mode == Position_ControlMode_Position) &&
									               (pos_mode == Position_ControlMode_Position || pos_mode == Position_ControlMode_Null);
									if( arrived || flip_stage_time.get_pass_time() >= FLIP_RETURN_MAX_S )
									{
										Position_Control_set_ZLock();
										Position_Control_set_XYLock();
										Attitude_Control_set_YawLock();
										flip_stage = 0;
										studio_msg.cmd = 0;
										PZStudio_Ack(PZStudio_Flip, 1);
									}
									break;
								}
								default: {
									flip_stage = 0;
									Attitude_Control_set_FlipMode(false);
									Altitude_Control_Enable();
									Position_Control_Enable();
									studio_msg.cmd = 0;
									break;
								}
							}
							break;
						}
						case 15: {		// 连续轨迹特技（0x2A PZStudio_Stunt，50Hz 闭环位置+速度+加速度前馈，无打点卡顿）
							switch( stunt_stage )
							{
								case 0: {	// 阶段 0：冻结初始位姿与航向，按曲率与安全高度规划 C2 连续轨迹参数
									bool cur_in_flight = false;
									get_is_inFlight(&cur_in_flight);
									if( !cur_in_flight )
									{
										studio_msg.cmd = 0;
										PZStudio_Ack(PZStudio_Stunt, 1);
										break;
									}

									get_Position_Ctrl(&stunt_origin);
									stunt_end_pos = stunt_origin;
									Quaternion att_init;
									get_Attitude_quat(&att_init);
									double heading_yaw = att_init.getYaw();
									fast_sin_cos( heading_yaw, &stunt_sin_yaw, &stunt_cos_yaw );

									Quaternion quatY_init;
									get_AirframeY_quat(&quatY_init);
									stunt_yaw0 = quatY_init.getYaw();

									double cur_laser_z = 100.0;
									Position_Sensor stunt_laser;
									if( GetPositionSensor( 15, &stunt_laser ) && stunt_laser.data.available )
										cur_laser_z = stunt_laser.data.position.z;

									stunt_type = (uint8_t)studio_msg.params[0];
									stunt_dir  = (uint8_t)studio_msg.params[1];
									double p1  = studio_msg.params[2];
									double p2  = studio_msg.params[3];
									double spd = constrain( studio_msg.params[4], 25.0, 85.0 );

									stunt_p1 = 0;
									stunt_p2 = 0;
									stunt_ramp = 0.65;
									stunt_duration = 2.0;
									stunt_last_led_idx = -1;

									if( stunt_type == 1 )
									{	// 绕圆飞行：R in [20, 200] cm，向心加速度 <= 135 cm/s^2
										double R = constrain( p1, 20.0, 200.0 );
										double v_lat_lim = safe_sqrt( 135.0 * R );
										double v = (spd < v_lat_lim) ? spd : v_lat_lim;
										double L = 2.0 * Pi * R;
										stunt_p1 = R;
										stunt_ramp = 0.70;
										stunt_duration = L / v + stunt_ramp;
										if( stunt_duration < 2.2 ) stunt_duration = 2.2;
									}
									else if( stunt_type == 2 )
									{	// 8 字绕飞：右圆+左圆，中心速度连续不停顿
										double R = constrain( p1, 20.0, 150.0 );
										double v_lat_lim = safe_sqrt( 130.0 * R );
										double v = (spd < v_lat_lim) ? spd : v_lat_lim;
										double L = 4.0 * Pi * R;
										stunt_p1 = R;
										stunt_ramp = 0.75;
										stunt_duration = L / v + stunt_ramp;
										if( stunt_duration < 3.6 ) stunt_duration = 3.6;
									}
									else if( stunt_type == 3 )
									{	// 波浪起伏：前飞 D cm + 正弦起伏 ±A cm（按实测激光高度安全限幅）
										double D = constrain( p1, 40.0, 300.0 );
										double A = constrain( p2, 15.0, 60.0 );
										double max_up = maxHeight - 15.0 - cur_laser_z;
										double max_dn = cur_laser_z - 25.0;
										double safe_A = (max_up < max_dn) ? max_up : max_dn;
										if( safe_A < 10.0 ) safe_A = 10.0;
										if( A > safe_A ) A = safe_A;
										double v_xy = (spd < 75.0) ? spd : 75.0;
										stunt_p1 = D;
										stunt_p2 = A;
										stunt_ramp = 0.70;
										double t_xy = D / v_xy + stunt_ramp;
										double t_z  = (2.0 * Pi * A) / 40.0 + stunt_ramp;
										stunt_duration = (t_xy > t_z) ? t_xy : t_z;
										if( stunt_duration < 2.2 ) stunt_duration = 2.2;
									}
									else if( stunt_type == 4 )
									{	// 螺旋上升/下降：XY 连续画圆同时 Z 平滑升降
										double R = constrain( p1, 20.0, 150.0 );
										bool is_down = (stunt_dir == 2);
										double H_req = constrain( p2, 20.0, 120.0 );
										double max_vert = is_down ? (cur_laser_z - 25.0) : (maxHeight - 15.0 - cur_laser_z);
										if( max_vert < 0.0 ) max_vert = 0.0;
										double H = (H_req < max_vert) ? H_req : max_vert;
										double v_lat_lim = safe_sqrt( 130.0 * R );
										double v = (spd < v_lat_lim) ? spd : v_lat_lim;
										double L = 2.0 * Pi * R;
										stunt_p1 = R;
										stunt_p2 = H;
										stunt_ramp = 0.75;
										double t_xy = L / v + stunt_ramp;
										double t_z  = (H > 1.0) ? (H / 35.0 + stunt_ramp) : 0.0;
										stunt_duration = (t_xy > t_z) ? t_xy : t_z;
										if( stunt_duration < 2.5 ) stunt_duration = 2.5;
									}
									else if( stunt_type == 5 )
									{	// 空中菱形：4 段 45° 斜线（每段 C2 顺滑加减速，转角利落无停顿）
										double side = constrain( p1, 25.0, 200.0 );
										double v = (spd < 75.0) ? spd : 75.0;
										stunt_p1 = side;
										stunt_leg_ramp = 0.45;
										stunt_leg_T = side / v + stunt_leg_ramp;
										if( stunt_leg_T < 1.0 ) stunt_leg_T = 1.0;
										stunt_duration = 4.0 * stunt_leg_T;
									}
									else if( stunt_type == 6 )
									{	// 炫彩陀螺秀：原地锁点连续匀速旋转 N 圈 + 每 90° 自动切换七彩大灯
										double turns = constrain( (double)((int)(p1 + 0.5)), 1.0, 5.0 );
										double max_yaw_deg = constrain( (double)getAttCtrlCfg()->maxYSp[0] * 0.62, 35.0, 110.0 );
										double omega = degree2rad( max_yaw_deg );
										stunt_p1 = turns;
										stunt_ramp = 0.60;
										stunt_duration = (2.0 * Pi * turns) / omega + stunt_ramp;
									}
									else
									{
										studio_msg.cmd = 0;
										PZStudio_Ack(PZStudio_Stunt, 1);
										break;
									}

									stunt_start_time = TIME::now();
									stunt_stage = 1;
									break;
								}
								case 1: {	// 阶段 1：50Hz 连续解析轨迹 + OffBoard 闭环位置/速度/加速度前馈
									double t = stunt_start_time.get_pass_time();
									bool finished = (t >= stunt_duration);
									if( finished )
										t = stunt_duration;

									double f = 0, l = 0, z = 0;
									double vf = 0, vl = 0, vz = 0;
									double af = 0, al = 0, az = 0;

									if( stunt_type == 1 )
									{	// 绕圆
										double u = 0, du = 0, ddu = 0;
										eval_c2_profile( t, stunt_duration, stunt_ramp, &u, &du, &ddu );
										double s_left = (stunt_dir == 2) ? 1.0 : -1.0;
										double R = stunt_p1;
										double th = 2.0 * Pi * u;
										double s_th = sin(th), c_th = cos(th);
										double w = 2.0 * Pi;
										double df  = w * R * c_th;
										double dl  = w * s_left * R * s_th;
										double ddf = -w * w * R * s_th;
										double ddl =  w * w * s_left * R * c_th;
										f  = R * s_th;
										l  = s_left * R * (1.0 - c_th);
										vf = df * du;
										vl = dl * du;
										af = ddf * du * du + df * ddu;
										al = ddl * du * du + dl * ddu;
									}
									else if( stunt_type == 2 )
									{	// 8 字绕飞（右圆 u in [0,0.5]，左圆 u in (0.5,1]，交叉处横向加速度平滑过渡）
										double u = 0, du = 0, ddu = 0;
										eval_c2_profile( t, stunt_duration, stunt_ramp, &u, &du, &ddu );
										double R = stunt_p1;
										bool first_half = (u <= 0.5);
										double s_left = first_half ? -1.0 : 1.0;
										double th = 4.0 * Pi * (first_half ? u : (u - 0.5));
										double s_th = sin(th), c_th = cos(th);
										double w = 4.0 * Pi;
										double df  = w * R * c_th;
										double dl  = w * s_left * R * s_th;
										double ddf = -w * w * R * s_th;
										double ddl =  w * w * s_left * R * c_th;
										double dist_mid = fabs(u - 0.5);
										if( dist_mid < 0.04 )
											ddl *= sin( 0.5 * Pi * (dist_mid / 0.04) );
										f  = R * s_th;
										l  = s_left * R * (1.0 - c_th);
										vf = df * du;
										vl = dl * du;
										af = ddf * du * du + df * ddu;
										al = ddl * du * du + dl * ddu;
									}
									else if( stunt_type == 3 )
									{	// 波浪起伏
										double u = 0, du = 0, ddu = 0;
										eval_c2_profile( t, stunt_duration, stunt_ramp, &u, &du, &ddu );
										double D = stunt_p1;
										double A = stunt_p2;
										double th = 2.0 * Pi * u;
										double s_th = sin(th), c_th = cos(th);
										double w = 2.0 * Pi;
										double dz  = w * A * c_th;
										double ddz = -w * w * A * s_th;
										f  = D * u;
										z  = A * s_th;
										vf = D * du;
										af = D * ddu;
										vz = dz * du;
										az = ddz * du * du + dz * ddu;
									}
									else if( stunt_type == 4 )
									{	// 螺旋上升/下降
										double u = 0, du = 0, ddu = 0;
										eval_c2_profile( t, stunt_duration, stunt_ramp, &u, &du, &ddu );
										double R = stunt_p1;
										double H = stunt_p2;
										double v_sign = (stunt_dir == 2) ? -1.0 : 1.0;
										double th = 2.0 * Pi * u;
										double s_th = sin(th), c_th = cos(th);
										double w = 2.0 * Pi;
										double df  = w * R * c_th;
										double dl  = -w * R * s_th;
										double ddf = -w * w * R * s_th;
										double ddl = -w * w * R * c_th;
										f  = R * s_th;
										l  = -R * (1.0 - c_th);
										z  = v_sign * H * u;
										vf = df * du;
										vl = dl * du;
										vz = v_sign * H * du;
										af = ddf * du * du + df * ddu;
										al = ddl * du * du + dl * ddu;
										az = v_sign * H * ddu;
									}
									else if( stunt_type == 5 )
									{	// 空中菱形（4 段 45° 斜线顺滑串联）
										double d = stunt_p1 * 0.7071067811865476;
										const double cf[5] = { 0.0, d, 2.0*d, d, 0.0 };
										const double cl[5] = { 0.0, -d, 0.0, d, 0.0 };
										int leg = (int)(t / stunt_leg_T);
										if( leg > 3 ) leg = 3;
										double local_t = t - leg * stunt_leg_T;
										double u = 0, du = 0, ddu = 0;
										eval_c2_profile( local_t, stunt_leg_T, stunt_leg_ramp, &u, &du, &ddu );
										double df = cf[leg + 1] - cf[leg];
										double dl = cl[leg + 1] - cl[leg];
										f  = cf[leg] + df * u;
										l  = cl[leg] + dl * u;
										vf = df * du;
										vl = dl * du;
										af = df * ddu;
										al = dl * ddu;
									}
									else if( stunt_type == 6 )
									{	// 炫彩陀螺秀（原地锁点 + 连续顺时针旋转 + 机载七彩灯光）
										double u = 0, du = 0, ddu = 0;
										eval_c2_profile( t, stunt_duration, stunt_ramp, &u, &du, &ddu );
										double total_rad = 2.0 * Pi * stunt_p1;
										double theta = total_rad * u;
										double omega_cur = total_rad * du;
										Attitude_Control_set_Target_Yaw_Offboard( stunt_yaw0 - theta, -omega_cur, 0.02 );
										static const uint8_t rainbow_pct[4][3] = {
											{  5, 65, 91 },	// Sky Blue
											{ 66, 33, 97 },	// Violet
											{  6, 73, 51 },	// Emerald
											{ 96, 62,  4 },	// Amber
										};
										int8_t led_idx = (int8_t)(((int)(theta / (0.5 * Pi))) % 4);
										if( led_idx != stunt_last_led_idx )
										{
											stunt_last_led_idx = led_idx;
											setLedManualCtrl( rainbow_pct[led_idx][0], rainbow_pct[led_idx][1], rainbow_pct[led_idx][2], false, 0 );
										}
									}

									double px_enu = BodyHeading2ENU_x( f,  l,  stunt_sin_yaw, stunt_cos_yaw );
									double py_enu = BodyHeading2ENU_y( f,  l,  stunt_sin_yaw, stunt_cos_yaw );
									double vx_enu = BodyHeading2ENU_x( vf, vl, stunt_sin_yaw, stunt_cos_yaw );
									double vy_enu = BodyHeading2ENU_y( vf, vl, stunt_sin_yaw, stunt_cos_yaw );
									double ax_enu = BodyHeading2ENU_x( af, al, stunt_sin_yaw, stunt_cos_yaw );
									double ay_enu = BodyHeading2ENU_y( af, al, stunt_sin_yaw, stunt_cos_yaw );

									Position_Control_set_TargetPosVelAccXY_OffBoard(
										stunt_origin.x + px_enu, stunt_origin.y + py_enu,
										vx_enu, vy_enu, ax_enu, ay_enu, 0.02 );
									Position_Control_set_TargetPosVelAccZ_OffBoard(
										stunt_origin.z + z, vz, az, 0.02 );
									if( stunt_type != 6 )
										Attitude_Control_set_YawLock();

									if( finished )
									{
										stunt_end_pos.x = stunt_origin.x + px_enu;
										stunt_end_pos.y = stunt_origin.y + py_enu;
										stunt_end_pos.z = stunt_origin.z + z;
										stunt_settle_time = TIME::now();
										stunt_stage = 2;
									}
									break;
								}
								case 2: {	// 阶段 2：终点平滑收敛 0.35s 后锁定悬停并回传完成
									Position_Control_set_TargetPosVelAccXY_OffBoard(
										stunt_end_pos.x, stunt_end_pos.y, 0, 0, 0, 0, 0.02 );
									Position_Control_set_TargetPosVelAccZ_OffBoard(
										stunt_end_pos.z, 0, 0, 0.02 );
									if( stunt_type == 6 )
										Attitude_Control_set_Target_Yaw_Offboard( stunt_yaw0, 0, 0.02 );
									else
										Attitude_Control_set_YawLock();

									if( stunt_settle_time.get_pass_time() >= 0.35 )
									{
										Position_Control_set_XYLock();
										Position_Control_set_ZLock();
										Attitude_Control_set_YawLock();
										stunt_stage = 0;
										studio_msg.cmd = 0;
										PZStudio_Ack(PZStudio_Stunt, 1);
									}
									break;
								}
								default: {
									stunt_stage = 0;
									Position_Control_set_XYLock();
									Position_Control_set_ZLock();
									Attitude_Control_set_YawLock();
									studio_msg.cmd = 0;
									break;
								}
							}
							break;
						}
						case 16: {		// 键盘/虚拟双摇杆连续遥控（0x27 PZStudio_VirtualRC，350ms 断链自动锁点悬停，下降触地自动上锁）
							static uint16_t vrc_ground_ticks = 0;
							double vrc_vx = 0, vrc_vy = 0, vrc_vz = 0, vrc_yaw = 0, vrc_age = 9.9;
							if( !PZStudio_GetVirtualRC(&vrc_vx, &vrc_vy, &vrc_vz, &vrc_yaw, &vrc_age) || vrc_age > 0.35 )
							{
								vrc_ground_ticks = 0;
								PZStudio_ResetVirtualRC();
								Position_Control_set_XYLock();
								Position_Control_set_ZLock();
								Attitude_Control_set_YawLock();
								studio_msg.cmd = 0;
								break;
							}

							bool cur_in_flight = false;
							get_is_inFlight(&cur_in_flight);
							Position_Sensor vrc_laser;
							bool has_laser = GetPositionSensor( 15, &vrc_laser ) && vrc_laser.data.available;

							// 模拟真遥控器拉低油门触地直接上锁：按住下降且已触地（激光 <= 7cm 或飞控判落地）维持 ~0.24s 自动停桨上锁
							bool near_ground = (!cur_in_flight) || (has_laser && vrc_laser.data.position.z <= 7.0);
							if( vrc_vz < -0.5 && near_ground )
							{
								vrc_ground_ticks++;
								Position_Control_set_XYLock();
								Attitude_Control_set_YawLock();
								Position_Control_set_TargetVelocityZ( vrc_vz > -22.0 ? vrc_vz : -22.0, 0.02 );
								if( vrc_ground_ticks >= 12 )
								{
									vrc_ground_ticks = 0;
									PZStudio_ResetVirtualRC();
									studio_msg.cmd = 0;
									Attitude_Control_Disable();
									xEventGroupClearBits(polygonEvents, (1<<0));
									return MR_OK;
								}
								break;
							}
							vrc_ground_ticks = 0;

							if( !cur_in_flight )
							{
								Position_Control_set_XYLock();
								Position_Control_set_ZLock();
								Attitude_Control_set_YawLock();
								break;
							}

							// 水平前后/左右速度闭环（机身 FLU 系，松杆自动刹车锁点）
							if( fabs(vrc_vx) > 0.5 || fabs(vrc_vy) > 0.5 )
								Position_Control_set_TargetVelocityBodyHeadingXY_AngleLimit( vrc_vx, vrc_vy, -1, -1, 0.02 );
							else
								Position_Control_set_XYLock();

							// 垂直升降速度闭环（上升带室内限高保护；下降离地 < 20cm 自动柔和减速着陆）
							if( vrc_vz > 0.5 )
							{
								if( has_laser && vrc_laser.data.position.z >= maxHeight - 10.0 )
									Position_Control_set_ZLock();
								else
									Position_Control_set_TargetVelocityZ( vrc_vz, 0.02 );
							}
							else if( vrc_vz < -0.5 )
							{
								double desc_vz = vrc_vz;
								if( has_laser && vrc_laser.data.position.z <= 20.0 && desc_vz < -22.0 )
									desc_vz = -22.0;
								Position_Control_set_TargetVelocityZ( desc_vz, 0.02 );
							}
							else
							{
								Position_Control_set_ZLock();
							}

							// 偏航角速度闭环（松杆自动锁航向）
							if( fabs(vrc_yaw) > 0.02 )
								Attitude_Control_set_Target_YawRate( vrc_yaw, 0.02 );
							else
								Attitude_Control_set_YawLock();
							break;
						}
						default: {
							double vrc_age = 9.9;
							if( PZStudio_GetVirtualRC(0, 0, 0, 0, &vrc_age) && vrc_age <= 0.35 )
							{
								studio_msg.cmd = 16;
								break;
							}
							Position_Control_set_ZLock();
							Position_Control_set_XYLock();
							Attitude_Control_set_YawLock();
							break;
						}
					}
				} 
				else if(polygonmode.mode == 0) 
				{
					static double homeZ = 0;
					static uint8_t homez_getflag = false;
					if(temp_msg.cmd == 3)
					{
						vector3<double> Position;
						get_Position_Ctrl(&Position);
						
						if(homez_getflag == false)
							homeZ = Position.z;
						
						homez_getflag = true;
					}
					else 
					{
						homez_getflag = false;
					}
					
					static uint8_t openmv_yaw_flag = false;
					static double first_openmv_yaw = 0;
					if(temp_msg.cmd == 11 || temp_msg.cmd == 4)
					{
						//读取模式配置
						ModeFuncCfg MFunc_cfg;
						ReadParamGroup( "MFunc", (uint64_t*)&MFunc_cfg, 0 );	
						
						if(openmv_yaw_flag == false && sdi_msg.params[0] == MFunc_cfg.openmv_atage_id[0])
						{
							double angle = sdi_msg.params[4];

							if ((angle >= 0 && angle < 45) || angle >= 315)
								first_openmv_yaw = 0;
							else if (angle >= 45 && angle < 135)
								first_openmv_yaw = 90;
							else if (angle >= 135 && angle < 225)
								first_openmv_yaw = 180;
							else
								first_openmv_yaw = 270;
							
							openmv_yaw_flag = true;
						}
					}
					else 
					{
						openmv_yaw_flag = false;
						first_openmv_yaw = 0;
					}
					
					double logbuf[6];
					logbuf[0] = homeZ;
					logbuf[1] = first_openmv_yaw;
					logbuf[2] = temp_msg.cmd;
					logbuf[3] = temp_msg.params[0];
					logbuf[4] = studio_msg.params[1];
					logbuf[5] = studio_msg.params[2];
					SDLog_Msg_DebugVect( "temp_msg", logbuf, 6 );
					
					switch(temp_msg.cmd) 
					{		//无屏编程台
						case 1: {		//LED控制
							Position_Control_set_ZLock();
							Position_Control_set_XYLock();
							setLedManualCtrl(temp_msg.params[0], temp_msg.params[1], temp_msg.params[2], false, 0 );
							//resumeTaskFlag = true;
							temp_msg.cmd = 0;
							break;
						}
						case 2: {		//LED关
							Position_Control_set_ZLock();
							Position_Control_set_XYLock();
							setLedManualCtrl(0, 0, 0, false, 0 );
							//resumeTaskFlag = true;
							temp_msg.cmd = 0;
							break;
						}
						case 3: {		//无人机起飞
//							//读取模式配置
//							ModeFuncCfg MFunc_cfg;
//							ReadParamGroup( "MFunc", (uint64_t*)&MFunc_cfg, 0 );
							
							Position_Control_set_XYLock();
							Attitude_Control_set_YawLock();
							double params[7];
							params[0] = 0;
							params[3] = nan("");
							params[4] = 0;	params[5] = 0;
							//params[6] = MFunc_cfg.openmv_takeoff_height[0];
							params[6] = temp_msg.params[0] - 0.05;
							
							bool inFlight;
							get_is_inFlight(&inFlight);
							if(inFlight == true)
							{
								vector3<double> Position;
								get_Position_Ctrl(&Position);
								Position_Sensor laser_sensor;
								if( GetPositionSensor( 15, &laser_sensor )){
									if(laser_sensor.data.available) {
										if(fabs(laser_sensor.data.position.z - (Position.z - homeZ)) > 50){
												// 激光数据与解算高度相差太大,降落
											isLaserHeightAbnormal = true;
										}
									}
								}
							}
							
							if(isLaserHeightAbnormal){
								Attitude_Control_set_YawLock();
								Position_Control_set_XYLock();
								Position_Control_set_TargetVelocityZ(-50);	
								break;	
							}
							
							int16_t res = Process_NavCmd( MAV_CMD_NAV_TAKEOFF, freq, MAV_FRAME_BODY_FLU, params, &navInf );
							if(  NavCmdRs_SuccessOrFault(res))
							{	//起飞完成
								
	//							Position_Sensor gps_sensor;
	//							static uint8_t count = 0;
	//							if( GetPositionSensor( 15, &gps_sensor )){
	//								if(gps_sensor.data.available) {
	//									if(gps_sensor.data.position.z>95){
	//										Position_Control_set_TargetVelocityZ(-5);
	//									}else if(gps_sensor.data.position.z<85){
	//										setLedManualCtrl(0,100, 0, false, 0 );
	//										Position_Control_set_TargetVelocityZ(5);
	//									}else{
	//										init_NavCmdInf(&navInf);
	//										Position_Control_set_ZLock();
	//										resumeTaskFlag = true;
	//										temp_msg.cmd = 0;
	//									}
	//								}else{
	//									Position_Control_set_ZLock();
	//									setLedManualCtrl(0,0, 100, false, 0 );
	//									os_delay(1);
	//								}
	//							}
								
			
//								if( GetPositionSensor( 15, &laser_sensor )){
//									if(laser_sensor.data.available) {
//										double heightDiff = laser_sensor.data.position.z - (MFunc_cfg.openmv_takeoff_height[0]*100);
//										if(fabs(heightDiff)>3){
//											Position_Control_set_XYLock();
//											Position_Control_set_TargetPositionZ(Position.z-heightDiff,fabs(heightDiff)>10 ? 20 : 5);
//										}else{
//											Position_Control_set_ZLock();
//											resumeTaskFlag = true;
//											temp_msg.cmd = 0;	
//											init_NavCmdInf(&navInf);										
//											break;				
//										}	
//									}else{
//										Position_Control_set_XYLock();
//										Position_Control_set_ZLock();
//									}
//								}
//								else
//								{
//									Position_Control_set_XYLock();
//									Position_Control_set_ZLock();
//								}

								Position_Control_set_ZLock();
								Position_Control_set_XYLock();
								resumeTaskFlag = true;
								temp_msg.cmd = 0;	
								init_NavCmdInf(&navInf);										
							}
							else
							{		
								//setLedManualCtrl(100,100, 100, false, 0 );
							}
							break;
						}
						case 4: {		//无人机降落
//							temp_msg.cmd = 0;
//							resumeTaskFlag = true;
//							Attitude_Control_Disable(1);
//							xEventGroupSetBits( polygonEvents , (1<<0) );
//							os_delay(0.5);
//							xEventGroupClearBits(polygonEvents, (1<<0));
//							return MR_Err;
							
							Quaternion quat;
							get_history_AirframeQuatY(&quat, 0.1);
							double roll = quat.getRoll();
							double pitch = quat.getPitch();
							double height = sdi_msg.params[3];

							//读取模式配置
							ModeFuncCfg MFunc_cfg;
							ReadParamGroup( "MFunc", (uint64_t*)&MFunc_cfg, 0 );	
							
							//倾角补偿
							double fix_y = -1*MFunc_cfg.openmv_compensation_ratio[0]*(height * tan((roll)));
							double fix_x = MFunc_cfg.openmv_compensation_ratio[0]*(height * tan((pitch)));
							
							double err_x = sdi_msg.params[2] + MFunc_cfg.openmv_offset_y_100[0];
							double err_y = -(sdi_msg.params[1] + MFunc_cfg.openmv_offset_x_100[0]);
							
							Position_Sensor laser_sensor;
							GetPositionSensor( 15, &laser_sensor );
							if(sdi_msg.params[0] == MFunc_cfg.openmv_atage_id[0] && laser_sensor.data.available && laser_sensor.data.position.z>50) 
							{// 有二维码信息则边降边调整
								double temp_yaw = sdi_msg.params[4];	
								//if(temp_yaw >= 4.0f && temp_yaw <= 356.0f) 
								if((temp_yaw >= 3.0f && temp_yaw <= 357.0f && first_openmv_yaw == 0) || 
									((temp_yaw >= 93.0f || temp_yaw <= 87.0f) && first_openmv_yaw == 90) ||
									((temp_yaw >= 183.0f || temp_yaw <= 177.0f) && first_openmv_yaw == 180) ||
									((temp_yaw >= 273.0f || temp_yaw <= 267.0f) && first_openmv_yaw == 270))
								{
									Position_Control_set_XYLock();
									Position_Control_set_ZLock();
									// 计算目标与当前角度差值
									float target = first_openmv_yaw;
									float error = fmodf(target - temp_yaw + 360.0f, 360.0f);
									
									debug_test[13] = first_openmv_yaw;
									debug_test[14] = temp_yaw;
									debug_test[15] = error;
									
									// 确定旋转方向
									if (error > 180.0f)
										Attitude_Control_set_Target_YawRate(degree2rad(15.0f)); 
									else
										Attitude_Control_set_Target_YawRate(degree2rad(-15.0f));  
								} 
								else if((fabs(err_x - fix_x) > 0.3f) || (fabs(err_y - fix_y) > 0.3f)) 
								{
									vector2<double> vel( (err_x - fix_x) * MFunc_cfg.openmv_lock_p[0], (err_y - fix_y) * MFunc_cfg.openmv_lock_p[0] );
									//vel.constrain(20);
									float angleLimit = MFunc_cfg.openmv_lock_angle_limit[0];
									Position_Control_set_TargetVelocityBodyHeadingXY_AngleLimit(
										vel.x, vel.y, 
										0.15, 0.15);							
									Attitude_Control_set_YawLock();
									Position_Control_set_TargetVelocityZ(-15);
								} 
								else 
								{
									Attitude_Control_set_YawLock();
									Position_Control_set_XYLock();
									Position_Control_set_TargetVelocityZ(-40);								
								}
							}
							else 
							{// 没有二维码信息或者高度低则快速降落
								Attitude_Control_set_YawLock();
								Position_Control_set_XYLock();
								Position_Control_set_TargetVelocityZ(-50);
								if((laser_sensor.data.available) && (laser_sensor.data.position.z<6)){
									temp_msg.cmd = 0;
									resumeTaskFlag = true;
									Attitude_Control_Disable(1);
									xEventGroupSetBits( polygonEvents , (1<<0) );
									os_delay(0.5);
									xEventGroupClearBits(polygonEvents, (1<<0));
									return MR_Err;
								}
							}						
							break;
						}
						case 5: {		//无人机前进
//							Attitude_Control_set_YawLock();
//							Position_Control_set_ZLock();
							double params[7];
							params[0] = 2;
							params[1] = 0;
							params[2] = 0;
							params[3] = 1000;
							params[4] = (0.5 * temp_msg.params[0]);	params[5] = 0;
							params[6] = 0;
							Position_Control_set_XYAutoSpeed(30);
							int16_t res = Process_NavCmd( MAV_CMD_NAV_WAYPOINT, freq, MAV_FRAME_BODY_FLU, params, &navInf );
							if( NavCmdRs_SuccessOrFault(res) ) {	//飞直线完成
								init_NavCmdInf(&navInf);
								temp_msg.cmd = 0;
								resumeTaskFlag = true;
							}
							break;
						}
						case 6: {		//无人机后退	
							double params[7];
							params[0] = 2;
							params[1] = 0;
							params[2] = 0;
							params[3] = 1000;
							params[4] = -1 * (0.5 * temp_msg.params[0]);	params[5] = 0;
							params[6] = 0;
							Position_Control_set_XYAutoSpeed(30);
							int16_t res = Process_NavCmd( MAV_CMD_NAV_WAYPOINT, freq, MAV_FRAME_BODY_FLU, params, &navInf );
							if( NavCmdRs_SuccessOrFault(res) ) {	//飞直线完成
								init_NavCmdInf(&navInf);
								temp_msg.cmd = 0;
								resumeTaskFlag = true;	
//								if(laser_height_should_hold_bool){
//									laser_height_hold_time = TIME::now();
//								}
							}
							break;
						}
						case 7: {		//无人机左移
							double params[7];
							params[0] = 2;
							params[1] = 0;
							params[2] = 0;
							params[3] = 1000;
							params[4] = 0;	
							params[5] = (0.5 * temp_msg.params[0]);
							params[6] = 0;
							Position_Control_set_XYAutoSpeed(30);
							int16_t res = Process_NavCmd( MAV_CMD_NAV_WAYPOINT, freq, MAV_FRAME_BODY_FLU, params, &navInf );
							if( NavCmdRs_SuccessOrFault(res) ) {	//飞直线完成
								init_NavCmdInf(&navInf);
								temp_msg.cmd = 0;
								resumeTaskFlag = true;
							}
							break;
						}
						case 8: {		//无人机右移
	//						Attitude_Control_set_YawLock();
	//						Position_Control_set_ZLock();
							double params[7];
							params[0] = 2;
							params[1] = 0;
							params[2] = 0;
							params[3] = 1000;
							params[4] = 0;	
							params[5] = -1 * (0.5 * temp_msg.params[0]);
							params[6] = 0;
							Position_Control_set_XYAutoSpeed(350);
							int16_t res = Process_NavCmd( MAV_CMD_NAV_WAYPOINT, freq, MAV_FRAME_BODY_FLU, params, &navInf );
							if( NavCmdRs_SuccessOrFault(res) ) {	//飞直线完成
								init_NavCmdInf(&navInf);
								temp_msg.cmd = 0;
								resumeTaskFlag = true;
							}
							break;
						}
						case 9: {		//无人机上升
	//						static uint8_t count = 0;
	//						Position_Control_set_XYLock();
	//						
	//						Position_Sensor gps_sensor;
	//						if( GetPositionSensor( 15, &gps_sensor )){
	//							if((gps_sensor.data.available) && (gps_sensor.data.position.z >= temp_msg.params[0] - 3)) {
	//								count ++;
	//								Position_Control_set_ZLock();
	//								if(count >= 10) {
	//									temp_msg.cmd = 0;
	//									resumeTaskFlag = true;
	//									count = 0;
	//								}
	//							} else {
	//								Position_Control_set_TargetVelocityZ(12);
	//								count = 0;
	//							}
	//						}
	//						break;
							
							vector3<double> Position;
							get_Position_Ctrl(&Position);
							Position_Sensor laser_sensor;
							Position_Control_set_XYLock();
							Attitude_Control_set_YawLock();
							if( GetPositionSensor( 15, &laser_sensor )){
								if(laser_sensor.data.available) {
									if(laser_sensor.data.position.z<maxHeight){
										if(temp_msg.params[0]>maxHeight)
											temp_msg.params[0]=maxHeight;
										double heightDiff = laser_sensor.data.position.z-temp_msg.params[0];
										if(fabs(heightDiff)>4){
											Position_Control_set_TargetPositionZ(Position.z-heightDiff, fabs(heightDiff)>10 ? 30 : 8);
										}else{
											Position_Control_set_ZLock();
											resumeTaskFlag = true;
											temp_msg.cmd = 0;
											break;		
										}
									}else{
									  // 限制高度
										Position_Control_set_ZLock();
										resumeTaskFlag = true;
										temp_msg.cmd = 0;
										break;											
									}
								}else
									Position_Control_set_ZLock();
							}
							else
							{
								Position_Control_set_ZLock();
							}						
							break;
						}
						case 10: {	//无人机下降
	//						static uint8_t count = 0;
	//						Position_Control_set_XYLock();
	//						Position_Sensor gps_sensor;
	//						if( GetPositionSensor( 15, &gps_sensor )){
	//							if((gps_sensor.data.available) && (gps_sensor.data.position.z <= temp_msg.params[0])) {
	//								count ++;
	//								Position_Control_set_ZLock();
	//								if(count >= 10) {
	//									temp_msg.cmd = 0;
	//									resumeTaskFlag = true;
	//									count = 0;
	//								}
	//							} else {
	//								Position_Control_set_TargetVelocityZ(-8);
	//								count = 0;
	//							}
	//						}
	//						break;
							
								vector3<double> Position;
								get_Position_Ctrl(&Position);
								Position_Sensor gps_sensor;
								Position_Control_set_XYLock();
								if( GetPositionSensor( 15, &gps_sensor )){
									if(gps_sensor.data.available) {
										double heightDiff = gps_sensor.data.position.z-(temp_msg.params[0]);
										if(fabs(heightDiff)>4){
											Position_Control_set_TargetPositionZ(Position.z-heightDiff, fabs(heightDiff)>10 ? 30 : 8);
										}else{
											Position_Control_set_ZLock();
											resumeTaskFlag = true;
											temp_msg.cmd = 0;
											break;		
										}
									}else
										Position_Control_set_ZLock();
								}
								else
								{
									Position_Control_set_ZLock();
								}						
								break;						
						}
						case 11: {	//无人机二维码定位
	//						bool inFlight;
	//						get_is_inFlight(&inFlight);
							
							Quaternion quat;
							get_history_AirframeQuatY(&quat, 0.1);
							double roll = quat.getRoll();
							double pitch = quat.getPitch();
							double height = sdi_msg.params[3];
							
							//读取模式配置
							ModeFuncCfg MFunc_cfg;
							ReadParamGroup( "MFunc", (uint64_t*)&MFunc_cfg, 0 );	
							
							//倾角补偿
							double fix_y = -1*MFunc_cfg.openmv_compensation_ratio[0] * (height * tan((roll)));
							double fix_x = 	  MFunc_cfg.openmv_compensation_ratio[0] * (height * tan((pitch)));
							
							double err_x = sdi_msg.params[2] + MFunc_cfg.openmv_offset_y_100[0];
							double err_y = -(sdi_msg.params[1] + MFunc_cfg.openmv_offset_x_100[0]);
							
							static double last_error_x,last_error_y;
							
							Position_Control_set_ZLock();
							if(sdi_msg.params[0] == MFunc_cfg.openmv_atage_id[0])
					//		if(sdi_msg.params[0] != -1)
							{
								double temp_yaw = sdi_msg.params[4];
								static bool yaw_first_lock = false;
								static double errorSumX = 0, errorSumY = 0;
								static TIME yaw_lock_pass_time(1);
								//if( (temp_yaw >= 3.0f && temp_yaw <= 357.0f && !yaw_first_lock) || (temp_yaw >= 3.0f && temp_yaw <= 357.0f )) 
								if((temp_yaw >= 3.0f && temp_yaw <= 357.0f && first_openmv_yaw == 0) || 
									((temp_yaw >= 93.0f || temp_yaw <= 87.0f) && first_openmv_yaw == 90) ||
									((temp_yaw >= 183.0f || temp_yaw <= 177.0f) && first_openmv_yaw == 180) ||
									((temp_yaw >= 273.0f || temp_yaw <= 267.0f) && first_openmv_yaw == 270))
								{
									Position_Control_set_XYLock();
									
									// 计算目标与当前角度差值
									float target = first_openmv_yaw;
									float error = fmodf(target - temp_yaw + 360.0f, 360.0f);
									
//									debug_test[13] = first_openmv_yaw;
//									debug_test[14] = temp_yaw;
//									debug_test[15] = error;
									
									// 确定旋转方向
									if (error > 180.0f)
										Attitude_Control_set_Target_YawRate(degree2rad(15.0f)); 
									else
										Attitude_Control_set_Target_YawRate(degree2rad(-15.0f));  
									
									if( (temp_yaw < 3.5f && temp_yaw > 356.5f) ){
										yaw_lock_pass_time = TIME::now();
										yaw_first_lock = true;
									}
									else
										yaw_first_lock = false;
									
									last_error_x = err_x - fix_x;
									last_error_y = err_y - fix_y;
								} 
								else 
								{
									Attitude_Control_set_YawLock();
									
									double x_offset = 0.0;
									static int comfirm_position_lock_count = 0;
									double error_x = err_x - fix_x;
									double error_y = err_y - fix_y;
									double openmv_error_threshold = MFunc_cfg.openmv_error_threshold[0];
									
									if((fabs(error_x) > openmv_error_threshold) || (fabs(error_y) > openmv_error_threshold)) 
									{
										errorSumX += (0.05 * error_x);
										if(fabs(errorSumX)>=20)
											errorSumX = errorSumX>0 ? 20 : -20;
										
										errorSumY += (0.05 * error_y);
										if(fabs(errorSumY)>=20)
											errorSumY = errorSumY>0 ? 20 : -20;
										
										double ouputX = MFunc_cfg.openmv_lock_p[0] * error_x + 0*(error_x - last_error_x) + (1) * errorSumX;
										double ouputY = MFunc_cfg.openmv_lock_p[0] * error_y + 0*(error_y - last_error_y) + (1) * errorSumY;
										
										//debug_test[13] = error_x;
										//debug_test[14] = error_y;
										//ebug_test[15]++;	

										last_error_x = error_x;
										last_error_y = error_y;
										
										vector2<double> vel( ouputX, ouputY );
										//vel.constrain(100);
										float angleLimit = MFunc_cfg.openmv_lock_angle_limit[0];
										Position_Control_set_TargetVelocityBodyHeadingXY_AngleLimit(
											vel.x, vel.y, 
											angleLimit, angleLimit);
										comfirm_position_lock_count=0;
									//	setLedManualCtrl(100, 0, 0, false, 0 );
									} 
									else 
									{
										//debug_test[15]--;	
										comfirm_position_lock_count++;
										if(comfirm_position_lock_count>=3)
										{
											Position_Control_set_XYLock();
											temp_msg.cmd = 0;
											resumeTaskFlag = true;
											yaw_first_lock = false;
											comfirm_position_lock_count = 0;
											errorSumX = 0;
											errorSumY = 0;
											last_error_x=0;
											last_error_y=0;
										}
										else
										{
											Attitude_Control_set_YawLock();
											Position_Control_set_ZLock();
											Position_Control_set_XYLock();
										}
									}
								}
							} 
							else 
							{
								Attitude_Control_set_YawLock();
								Position_Control_set_XYLock();
								Position_Control_set_ZLock();
							}
							  break;
						}
						case 12: {	//无人机逆时针旋转
							Position_Control_set_XYLock();
							Position_Control_set_ZLock();
						//	Attitude_Control_set_Target_YawRelative(temp_msg.params[0]);
							double yawTrackErr;
							Attitude_Control_get_YawTrackErr(&yawTrackErr);
							if( yawTrackErr < 0.01 ) {
								temp_msg.cmd = 0;
								resumeTaskFlag = true;
							}
							break;
						}
						case 13: {	//无人机顺时针旋转
							Position_Control_set_XYLock();
							Position_Control_set_ZLock();
					//		Attitude_Control_set_Target_YawRelative(-temp_msg.params[0]);
							double yawTrackErr;
							Attitude_Control_get_YawTrackErr(&yawTrackErr);
							if( yawTrackErr < 0.01 ) {
								temp_msg.cmd = 0;
								resumeTaskFlag = true;
							}
							break;
						}
						
						case 16: {		// 键盘/虚拟双摇杆连续遥控（0x27 PZStudio_VirtualRC，350ms 断链自动锁点悬停，下降触地自动上锁）
							static uint16_t vrc_ground_ticks = 0;
							double vrc_vx = 0, vrc_vy = 0, vrc_vz = 0, vrc_yaw = 0, vrc_age = 9.9;
							if( !PZStudio_GetVirtualRC(&vrc_vx, &vrc_vy, &vrc_vz, &vrc_yaw, &vrc_age) || vrc_age > 0.35 )
							{
								vrc_ground_ticks = 0;
								PZStudio_ResetVirtualRC();
								Position_Control_set_XYLock();
								Position_Control_set_ZLock();
								Attitude_Control_set_YawLock();
								studio_msg.cmd = 0;
								break;
							}

							bool cur_in_flight = false;
							get_is_inFlight(&cur_in_flight);
							Position_Sensor vrc_laser;
							bool has_laser = GetPositionSensor( 15, &vrc_laser ) && vrc_laser.data.available;

							// 模拟真遥控器拉低油门触地直接上锁：按住下降且已触地（激光 <= 7cm 或飞控判落地）维持 ~0.24s 自动停桨上锁
							bool near_ground = (!cur_in_flight) || (has_laser && vrc_laser.data.position.z <= 7.0);
							if( vrc_vz < -0.5 && near_ground )
							{
								vrc_ground_ticks++;
								Position_Control_set_XYLock();
								Attitude_Control_set_YawLock();
								Position_Control_set_TargetVelocityZ( vrc_vz > -22.0 ? vrc_vz : -22.0, 0.02 );
								if( vrc_ground_ticks >= 12 )
								{
									vrc_ground_ticks = 0;
									PZStudio_ResetVirtualRC();
									studio_msg.cmd = 0;
									Attitude_Control_Disable();
									xEventGroupClearBits(polygonEvents, (1<<0));
									return MR_OK;
								}
								break;
							}
							vrc_ground_ticks = 0;

							if( !cur_in_flight )
							{
								Position_Control_set_XYLock();
								Position_Control_set_ZLock();
								Attitude_Control_set_YawLock();
								break;
							}

							// 水平前后/左右速度闭环（机身 FLU 系，松杆自动刹车锁点）
							if( fabs(vrc_vx) > 0.5 || fabs(vrc_vy) > 0.5 )
								Position_Control_set_TargetVelocityBodyHeadingXY_AngleLimit( vrc_vx, vrc_vy, -1, -1, 0.02 );
							else
								Position_Control_set_XYLock();

							// 垂直升降速度闭环（上升带室内限高保护；下降离地 < 20cm 自动柔和减速着陆）
							if( vrc_vz > 0.5 )
							{
								if( has_laser && vrc_laser.data.position.z >= maxHeight - 10.0 )
									Position_Control_set_ZLock();
								else
									Position_Control_set_TargetVelocityZ( vrc_vz, 0.02 );
							}
							else if( vrc_vz < -0.5 )
							{
								double desc_vz = vrc_vz;
								if( has_laser && vrc_laser.data.position.z <= 20.0 && desc_vz < -22.0 )
									desc_vz = -22.0;
								Position_Control_set_TargetVelocityZ( desc_vz, 0.02 );
							}
							else
							{
								Position_Control_set_ZLock();
							}

							// 偏航角速度闭环（松杆自动锁航向）
							if( fabs(vrc_yaw) > 0.02 )
								Attitude_Control_set_Target_YawRate( vrc_yaw, 0.02 );
							else
								Attitude_Control_set_YawLock();
							break;
						}
						default: {
							double vrc_age = 9.9;
							if( PZStudio_GetVirtualRC(0, 0, 0, 0, &vrc_age) && vrc_age <= 0.35 )
							{
								studio_msg.cmd = 16;
								break;
							}
							Position_Control_set_ZLock();
							Position_Control_set_XYLock();
							Attitude_Control_set_YawLock();
							break;
						}
					}
					if(resumeTaskFlag) {
						//vTaskResume(Block_Task_Ctrl.task_handle);
						xEventGroupSetBits( polygonEvents , (1<<0) );
					}
				}
			}
		}
		else
		{	//手动飞行模式（包含定高定点控制）
			Manual_Mode:
			abort_flip_to_safe();
			abort_stunt_to_safe();
			if( rc.available )
			{				
				/*判断退出模式*/
					//获取飞行状态
					bool inFlight;
					get_is_inFlight(&inFlight);
					if( rc.data[0] > 30 )
					{
						exit_mode_counter_rs = 480;
						if( exit_mode_counter < exit_mode_counter_rs )
							exit_mode_counter = exit_mode_counter_rs;
					}
					//降落后自动加锁
					if( inFlight==false && rc.data[0]<30 )
					{
						if( ++exit_mode_counter >= 500 )
						{
							Attitude_Control_Disable();
							return MR_OK;
						}
					}
					else
						exit_mode_counter = exit_mode_counter_rs;
					//手势强制加锁
					if( rc.data[0] < 10 && rc.data[1] < 10 && rc.data[2] < 10 && rc.data[3] > 90 )
					{
						if( ++exit_mode_Gcounter >= 50 )
						{
							Attitude_Control_Disable();
							return MR_OK;
						}
					}
					else
						exit_mode_Gcounter = 0;
				/*判断退出模式*/
					
				/*判断模式*/
					uint8_t MF_mode = 0;
					if( rc.data[4]<1.0/6*100 )
						MF_mode = MFunc_cfg.Bt1AFunc1[0];
					else if( rc.data[4]<2.0/6*100 )
						MF_mode = MFunc_cfg.Bt1AFunc2[0];
					else if( rc.data[4]<3.0/6*100 )
						MF_mode = MFunc_cfg.Bt1AFunc3[0];
					else if( rc.data[4]<4.0/6*100 )
						MF_mode = MFunc_cfg.Bt1AFunc4[0];
					else if( rc.data[4]<5.0/6*100 )
						MF_mode = MFunc_cfg.Bt1AFunc5[0];
					else if( rc.data[4]<6.0/6*100 )
						MF_mode = MFunc_cfg.Bt1AFunc6[0];
				/*判断模式*/
					
					if(polygonmode.control == 0) {
						MF_mode = 2;
					} else if(polygonmode.control == 1){
						MF_mode = 1;
					}
					
					if(cMode == 0) {
						MF_mode = 2;
					} else if(cMode == 1) {
						MF_mode = 1;
					}
				
				//切换定高定点
				if( MF_mode==2 )
					Position_Control_Enable();
				else if( MF_mode==1 )
					Position_Control_Disable();
				bool pos_ena;
				is_Position_Control_Enabled(&pos_ena);
					
				//油门杆控制垂直速度
				if( in_symmetry_range_mid( rc.data[0] , 50 , 5 ) )
					Position_Control_set_ZLock();
				else
				{
//					double thr_stick = remove_deadband( rc.data[0] - 50.0 , 5.0 );
//					if( thr_stick > 0 )
//						thr_stick *= getPosCtrlCfg()->maxVelUp[0] / 50;
//					else
//						thr_stick *= getPosCtrlCfg()->maxVelDown[0] / 50;
//					Position_Control_set_TargetVelocityZ(thr_stick);
					double thr_stick = remove_deadband( rc.data[0] - 50.0 , 5.0 );
					if( thr_stick > 0 )
					{
						bool lockH = false;
						if( maxHeight > 20 )
						{
							double homeZ = 0;
							getHomeLocalZ( &homeZ, 0, 0.01 );
							vector3<double> position;
							get_Position_Ctrl(&position);
							double heightAboveGround = position.z - homeZ;
							
							if( heightAboveGround > (maxHeight+100) )
								lockH = true;
						}
						if( lockH )
							Position_Control_set_ZLock();
						else
						{
							thr_stick *= getPosCtrlCfg()->maxVelUp[0] / 50;
							Position_Control_set_TargetVelocityZ(thr_stick);
						}
					}
					else
					{
						thr_stick *= getPosCtrlCfg()->maxVelDown[0] / 50;
						Position_Control_set_TargetVelocityZ(thr_stick);
					}					
				}
				
				if( pos_ena )
				{
					//上报模式状态
					setCurrentFlyMode(AFunc_PosHold);
					
					//俯仰横滚杆控水平速度
					if( in_symmetry_range_mid( rc.data[3] , 50 , 5 ) && in_symmetry_range_mid( rc.data[2] , 50 , 5 ) )
						Position_Control_set_XYLock();
					else
					{
						double RPCtrlScale = atan2( getPosCtrlCfg()->maxAccXY[0] / 50.0, GravityAcc );
						double XYCtrlScale = getPosCtrlCfg()->maxVelXY[0] / 50.0;						
						double roll_sitck_d = remove_deadband( rc.data[3] - 50.0, 5.0 );
						double pitch_sitck_d = remove_deadband( rc.data[2] - 50.0, 5.0 );
						vector3<double> velocityFLU;
						get_VelocityFLU_Ctrl(&velocityFLU);
						double vel_stick_err_pitch = velocityFLU.x/XYCtrlScale - pitch_sitck_d;
						double vel_stick_err_roll = velocityFLU.y/XYCtrlScale - -roll_sitck_d;
						Position_Control_set_TargetVelocityBodyHeadingXY_AngleLimit( \
							pitch_sitck_d * XYCtrlScale ,\
							-roll_sitck_d * XYCtrlScale , \
							fabs( vel_stick_err_roll  )*RPCtrlScale, \
							fabs( vel_stick_err_pitch )*RPCtrlScale \
						);
					}
				}
				else
				{
					//上报模式状态
					setCurrentFlyMode(AFunc_AltHold);
					
					//补偿风力扰动
					vector3<double> WindDisturbance;
					get_WindDisturbance( &WindDisturbance );
					Quaternion attitude;
					get_Attitude_quat(&attitude);
					double yaw = attitude.getYaw();		
					double sin_Yaw, cos_Yaw;
					fast_sin_cos( yaw, &sin_Yaw, &cos_Yaw );
					double WindDisturbance_Bodyheading_x = ENU2BodyHeading_x( WindDisturbance.x , WindDisturbance.y , sin_Yaw , cos_Yaw );
					double WindDisturbance_Bodyheading_y = ENU2BodyHeading_y( WindDisturbance.x , WindDisturbance.y , sin_Yaw , cos_Yaw );
					//俯仰横滚杆控俯仰横滚
					double RPCtrlScale = degree2rad( getAttCtrlCfg()->maxLean[0] / 50.0 );
	//				Attitude_Control_set_Target_RollPitch( 
	//					( rc.data[3] - 50 )*RPCtrlScale - atan2(-WindDisturbance_Bodyheading_y , GravityAcc ),
	//					( rc.data[2] - 50 )*RPCtrlScale - atan2( WindDisturbance_Bodyheading_x , GravityAcc ) 
	//				);
					Attitude_Control_set_Target_RollPitch( 
						( rc.data[3] - 50 )*RPCtrlScale,
						( rc.data[2] - 50 )*RPCtrlScale
					);
				}
				
				//偏航杆在中间锁偏航
				//不在中间控制偏航速度
				double YCtrlScale = degree2rad( getAttCtrlCfg()->maxYSp[0] / 50.0 );
				if( in_symmetry_range_mid( rc.data[1] , 50 , 5 ) )
					Attitude_Control_set_YawLock();
				else
					Attitude_Control_set_Target_YawRate( ( 50 - rc.data[1] )*YCtrlScale );
			}
			else
			{
				last_SfRTL = true;
				//无遥控信号进入安全模式
				enter_MSafe();
				/*判断退出模式*/
					bool inFlight;
					get_is_inFlight(&inFlight);
					if( inFlight==false )
					{
						Attitude_Control_Disable();
						return MR_OK;
					}
				/*判断退出模式*/
				
			}
		}
	}
	return MR_OK;
}
