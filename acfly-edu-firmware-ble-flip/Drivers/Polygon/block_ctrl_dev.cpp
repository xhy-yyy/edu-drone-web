#include "block_ctrl_dev.hpp"
#include "block_ctrl.hpp"
#include "Commulink.hpp"
#include <stdbool.h>
#include <FreeRTOS.h>
#include <task.h>
#include "Modes.hpp"
#include "condition_and_event.hpp"
#include "Parameters.hpp"

#include "ControlSystem.hpp"
#include "MeasurementSystem.hpp"
#include "Sensors.hpp"
#include "AC_Math.hpp"
#include "Modes.hpp"
#include "event_groups.h"

//portMUX_TYPE pz_duino_spinlock = portMUX_INITIALIZER_UNLOCKED;
int pz_duino_init_flag = 0;
Block_Eyes_t  Block_Eyes_Ctrl={0,0,255};
int block_ctrl_distance = 0;
extern Process_Task_Ctrl_t Block_Task_Ctrl;
EventGroupHandle_t polygonEvents = xEventGroupCreate();

static int current_position_z = 0;

extern float debug_test[30];
/* 避障传感器,条件控制 */
int get_distance_state (){
	if(0<block_ctrl_distance&&block_ctrl_distance<60){
		return 1;
	}
	return 0;
}


unsigned long dzzzy = 0;

/* 设置避障传感器的距离，可以删除 */
void set_distance(float distance){
//	if(distance > 5) {
		block_ctrl_distance = (int)distance ;//LPF2_T2();
	//	debug_test[28] = block_ctrl_distance;
//	}
	//printf("tim = %ld\r\n",millis() - dzzzy);
	//dzzzy = millis();
	//printf("dis = %d\r\n",block_ctrl_distance);
}

/*调速使用，这里留空返回即可*/
int Block_Car_Motor_Speed(Block_Process_ctrl_t *process_ctrl){
//	int temp_data = sys_map(process_ctrl->arg.arg3,0,100,40,60);
//	if(process_ctrl->arg.arg1 == 0){
//		/* 全部电机 */
//	}else{
//	}
	return 1;
}




int flag_i = 0;

/* 执行前进 */
int Block_Car_Advance(Block_Process_ctrl_t *process_ctrl, Block_Motor_Ctrl * conf_stack){
	switch(process_ctrl->state) {
		case 0: {
			ModeMsg msg;
			msg.cmd_type = 2;
			msg.cmd = 5;			
			msg.params[0] = process_ctrl->arg_all;
			SendMsgToMode( msg, 1 );
			process_ctrl->state = 1;
			return 0;
			//break;
		}
		case 1: {
			uint32_t event =  xEventGroupWaitBits( polygonEvents, (1<<0), pdTRUE, pdFALSE, 1 );
			if( (event & (1<<0)) == (1<<0) ){
				process_ctrl->state = 0;
				xEventGroupClearBits( polygonEvents, (1<<0) );
				return 1;
			}else{
				return 0;
			}
		}
		default:{
			return 1;
		}
	}
//	ModeMsg msg;
//	msg.cmd_type = 2;
//	msg.cmd = 5;			
//	msg.params[0] = process_ctrl->arg_all;
//	SendMsgToMode( msg, 0 );
//	vTaskSuspend(Block_Task_Ctrl.task_handle);
//	os_delay(0.01);
//	process_ctrl->state = 0;

//	return 1;
}







/* 无人机后退 */
int Block_Car_Retreat(Block_Process_ctrl_t *process_ctrl, Block_Motor_Ctrl * conf_stack){
	switch(process_ctrl->state) {
		case 0: {
			ModeMsg msg;
			msg.cmd_type = 2;
			msg.cmd = 6;	
			msg.params[0] = process_ctrl->arg_all;	
			SendMsgToMode( msg, 1 );
			process_ctrl->state = 1;
			return 0;
			//break;
		}
		case 1: {
			uint32_t event =  xEventGroupWaitBits( polygonEvents, (1<<0), pdTRUE, pdFALSE, 1 );
			if( (event & (1<<0)) == (1<<0) ){
				process_ctrl->state = 0;
				xEventGroupClearBits( polygonEvents, (1<<0) );
				return 1;
			}else{
				return 0;
			}
		}
		default:{
			return 1;
		}
	}
//	ModeMsg msg;
//	msg.cmd_type = 2;
//	msg.cmd = 6;	
//	msg.params[0] = process_ctrl->arg_all;	
//	SendMsgToMode( msg, 0 );
//	vTaskSuspend(Block_Task_Ctrl.task_handle);
//	os_delay(0.01);
//	process_ctrl->state = 0;
	
//	return 1;
}



/* 无人机左移 */
int Block_Move_Left(Block_Process_ctrl_t *process_ctrl, Block_Motor_Ctrl * conf_stack){
	switch(process_ctrl->state) {
		case 0: {
			ModeMsg msg;
			msg.cmd_type = 2;
			msg.cmd = 7;		
			msg.params[0] = process_ctrl->arg_all;	
			SendMsgToMode( msg, 1 );
			process_ctrl->state = 1;
			return 0;
			//break;
		}
		case 1: {
			uint32_t event =  xEventGroupWaitBits( polygonEvents, (1<<0), pdTRUE, pdFALSE, 1 );
			if( (event & (1<<0)) == (1<<0) ){
				process_ctrl->state = 0;
				xEventGroupClearBits( polygonEvents, (1<<0) );
				return 1;
			}else{
				return 0;
			}
		}
		default:{
			return 1;
		}
	}	
	
//	ModeMsg msg;
//	msg.cmd_type = 2;
//	msg.cmd = 7;	
//	msg.params[0] = process_ctrl->arg_all;	
//	SendMsgToMode( msg, 0 );
//	vTaskSuspend(Block_Task_Ctrl.task_handle);
//	os_delay(0.01);
//	process_ctrl->state = 0;
//	
//	return 1;
}






/* 无人机右移 */
int Block_Move_Right(Block_Process_ctrl_t *process_ctrl, Block_Motor_Ctrl * conf_stack){
		switch(process_ctrl->state) {
		case 0: {
			ModeMsg msg;
			msg.cmd_type = 2;
			msg.cmd = 8;		
			msg.params[0] = process_ctrl->arg_all;	
			SendMsgToMode( msg, 1 );
			process_ctrl->state = 1;
			return 0;
			//break;
		}
		case 1: {
			uint32_t event =  xEventGroupWaitBits( polygonEvents, (1<<0), pdTRUE, pdFALSE, 1 );
			if( (event & (1<<0)) == (1<<0) ){
				process_ctrl->state = 0;
				xEventGroupClearBits( polygonEvents, (1<<0) );
				return 1;
			}else{
				return 0;
			}
		}
		default:{
			return 1;
		}
	}	
	
	
//	ModeMsg msg;
//	msg.cmd_type = 2;
//	msg.cmd = 8;	
//	msg.params[0] = process_ctrl->arg_all;	
//	SendMsgToMode( msg, 0 );
//	vTaskSuspend(Block_Task_Ctrl.task_handle);
//	os_delay(0.01);
//	process_ctrl->state = 0;
//	
//	return 1;
}




/* 无人机上升 */
int Block_Move_Up(Block_Process_ctrl_t *process_ctrl, Block_Motor_Ctrl * conf_stack){
		switch(process_ctrl->state) {
		case 0: {
			ModeMsg msg;
			msg.cmd_type = 2;
			msg.cmd = 9;	
			
//			Position_Sensor gps_sensor;
//			do {
//				os_delay(0.01);
//				GetPositionSensor( 15, &gps_sensor );
//			} while(gps_sensor.data.available != true);

//			msg.params[0] = (process_ctrl->arg_all * 50) + gps_sensor.data.position.z;	
			msg.params[0] = (process_ctrl->arg_all * 50) + current_position_z;
			current_position_z = msg.params[0];
			SendMsgToMode( msg, 1 );
			process_ctrl->state = 1;
			return 0;
			//break;
		}
		case 1: {
			uint32_t event =  xEventGroupWaitBits( polygonEvents, (1<<0), pdTRUE, pdFALSE, 1 );
			if( (event & (1<<0)) == (1<<0) ){
				process_ctrl->state = 0;
				xEventGroupClearBits( polygonEvents, (1<<0) );
				return 1;
			}else{
				return 0;
			}
		}
		default:{
			return 1;
		}
	}		
	
	
//	ModeMsg msg;
//	msg.cmd_type = 2;
//	msg.cmd = 9;	
//	
//	Position_Sensor gps_sensor;
//	do {
//		os_delay(0.01);
//		GetPositionSensor( 15, &gps_sensor );
//	} while(gps_sensor.data.available != true);
//	
//	msg.params[0] = (process_ctrl->arg_all * 50) + gps_sensor.data.position.z;	
//	SendMsgToMode( msg, 0 );
//	vTaskSuspend(Block_Task_Ctrl.task_handle);
//	os_delay(0.01);
//	process_ctrl->state = 0;
//	
//	return 1;
}


/* 无人机下降 */
int Block_Move_Down(Block_Process_ctrl_t *process_ctrl, Block_Motor_Ctrl * conf_stack){
		switch(process_ctrl->state) {
		case 0: {
			ModeMsg msg;
			msg.cmd_type = 2;
			msg.cmd = 10;	
			
//			Position_Sensor gps_sensor;
//			do {
//				os_delay(0.01);
//				GetPositionSensor( 15, &gps_sensor );
//			} while(gps_sensor.data.available != true);
			
//			msg.params[0] = gps_sensor.data.position.z - (process_ctrl->arg_all * 50);	
			msg.params[0] = current_position_z - (process_ctrl->arg_all * 50);
			current_position_z = msg.params[0];
			SendMsgToMode( msg, 1 );
			process_ctrl->state = 1;
			return 0;
			//break;
		}
		case 1: {
			uint32_t event =  xEventGroupWaitBits( polygonEvents, (1<<0), pdTRUE, pdFALSE, 1 );
			if( (event & (1<<0)) == (1<<0) ){
				process_ctrl->state = 0;
				xEventGroupClearBits( polygonEvents, (1<<0) );
				return 1;
			}else{
				return 0;
			}
		}
		default:{
			return 1;
		}
	}	
		
	
	
//	ModeMsg msg;
//	msg.cmd_type = 2;
//	msg.cmd = 10;	
//	
//	Position_Sensor gps_sensor;
//	do {
//		os_delay(0.01);
//		GetPositionSensor( 15, &gps_sensor );
//	} while(gps_sensor.data.available != true);
//	
//	msg.params[0] = gps_sensor.data.position.z - (process_ctrl->arg_all * 50);	
//	SendMsgToMode( msg, 0 );
//	vTaskSuspend(Block_Task_Ctrl.task_handle);
//	os_delay(0.01);
//	process_ctrl->state = 0;
//	
//	return 1;
}





/* 无人机定位二维码 */
int Block_Souch_Qr(Block_Process_ctrl_t *process_ctrl, Block_Motor_Ctrl * conf_stack){
	switch(process_ctrl->state) {
		case 0: {
			ModeMsg msg;
			msg.cmd_type = 2;
			msg.cmd = 11;	
			msg.params[0] = process_ctrl->arg_all;	
			msg.params[1] = TIME::get_System_Run_Time();
			process_ctrl->state = 1;
			SendMsgToMode( msg, 1 );
			return 0;
			//break;
		}
		case 1: {
			uint32_t event =  xEventGroupWaitBits( polygonEvents, (1<<0), pdTRUE, pdFALSE, 1 );
			if( (event & (1<<0)) == (1<<0) ){
				process_ctrl->state = 0;
				xEventGroupClearBits( polygonEvents, (1<<0) );
				return 1;
			}else{
				return 0;
			}
		}
		default:{
			return 1;
		}
	}	
	
//	ModeMsg msg;
//	msg.cmd_type = 2;
//	msg.cmd = 11;	
//	SendMsgToMode( msg, 0 );
//	vTaskSuspend(Block_Task_Ctrl.task_handle);
//	os_delay(0.01);
//	process_ctrl->state = 0;
//	
//	return 1;
}

/*逆时针旋转*/
int Block_Turn_Left_Angle(Block_Process_ctrl_t *process_ctrl, Block_Motor_Ctrl * conf_stack){
	switch(process_ctrl->state) {
		case 0: {
			ModeMsg msg;
			msg.cmd_type = 2;
			msg.cmd = 12;	
			msg.params[0] = degree2rad((double)process_ctrl->arg_all);
			Attitude_Control_set_Target_YawRelative(msg.params[0]);
			SendMsgToMode( msg, 1 );
			process_ctrl->state = 1;
			return 0;
			//break;
		}
		case 1: {
			uint32_t event =  xEventGroupWaitBits( polygonEvents, (1<<0), pdTRUE, pdFALSE, 1 );
			if( (event & (1<<0)) == (1<<0) ){
				process_ctrl->state = 0;
				xEventGroupClearBits( polygonEvents, (1<<0) );
				return 1;
			}else{
				return 0;
			}
		}
		default:{
			return 1;
		}
	}		
	
	
//	ModeMsg msg;
//	msg.cmd_type = 2;
//	msg.cmd = 12;	
//	
////	Quaternion quat;
////	get_history_AirframeQuatY(&quat,0.1);
////	double hist_yaw = quat.getYaw();
////	
////	msg.params[0] = fmod((process_ctrl->arg_all + hist_yaw), 360.0);	
//	msg.params[0] = degree2rad((double)process_ctrl->arg_all);
//	Attitude_Control_set_Target_YawRelative(msg.params[0]);
//	SendMsgToMode( msg, 0 );
//	vTaskSuspend(Block_Task_Ctrl.task_handle);
//	os_delay(0.01);
//	process_ctrl->state = 0;
//	
//	return 1;
}










/* 顺时针旋转 */
int Block_Turn_Right_Angle(Block_Process_ctrl_t *process_ctrl, Block_Motor_Ctrl * conf_stack){
	switch(process_ctrl->state) {
		case 0: {
			ModeMsg msg;
			msg.cmd_type = 2;
			msg.cmd = 13;	
			msg.params[0] = degree2rad((double)process_ctrl->arg_all);
			Attitude_Control_set_Target_YawRelative(-msg.params[0]);
			SendMsgToMode( msg, 1 );
			process_ctrl->state = 1;
			return 0;
			//break;
		}
		case 1: {
			uint32_t event =  xEventGroupWaitBits( polygonEvents, (1<<0), pdTRUE, pdFALSE, 1 );
			if( (event & (1<<0)) == (1<<0) ){
				process_ctrl->state = 0;
				xEventGroupClearBits( polygonEvents, (1<<0) );
				return 1;
			}else{
				return 0;
			}
		}
		default:{
			return 1;
		}
	}			
	
//	ModeMsg msg;
//	msg.cmd_type = 2;
//	msg.cmd = 13;	
//	
////	Quaternion quat;
////	get_history_AirframeQuatY(&quat,0.1);
////	double hist_yaw = quat.getYaw();
////	
////	if(hist_yaw > process_ctrl->arg_all) {
////		msg.params[0] = fmod((hist_yaw - process_ctrl->arg_all), 360.0);	
////	} else {
////		msg.params[0] = fabs(hist_yaw - process_ctrl->arg_all);
////	}
//	msg.params[0] = degree2rad((double)process_ctrl->arg_all);
//	Attitude_Control_set_Target_YawRelative(-msg.params[0]);
//	SendMsgToMode( msg, 0 );
//	vTaskSuspend(Block_Task_Ctrl.task_handle);
//	os_delay(0.01);
//	process_ctrl->state = 0;
//	
//	return 1;
}









/* 这个留空控制返回即可 */
int Block_Gpio_Ctrl(Block_Process_ctrl_t *process_ctrl){
	process_ctrl->state = 0;
	return 1;
}



/* 舵机控制 */
int  Block_Servo_Turn(Block_Process_ctrl_t *process_ctrl){
	#if 0
	switch(process_ctrl->state){
		case(0):{
			process_ctrl->delay = millis();
			Turn_Servo(process_ctrl->arg.arg2,process_ctrl->arg.arg1);
			Local_Turn_Servo(process_ctrl->arg.arg2,process_ctrl->arg.arg1);
			process_ctrl->state=1;
			break;
		}
		case(1):{
			if(millis()-process_ctrl->delay>500){
				process_ctrl->state=0;
				return 1;
			}
			break;
		}
		
	}
	#endif
	return 1;
}




/* 按喇叭，也是无人机的起飞和降落指令控制 */
int  Block_Car_Trumpet(Block_Process_ctrl_t *process_ctrl){
	if(process_ctrl->arg_all == 1){		//起飞
		/* 解锁 延迟 */
		switch(process_ctrl->state) {
			case 0: {
				ModeMsg msg1;
				msg1.cmd = MAV_CMD_COMPONENT_ARM_DISARM;
				msg1.cmd_type = 4;
				msg1.params[0] = 1;
				SendMsgToMode( msg1, 1 );
				
				setLedManualCtrl(100, 100, 0, false, 0 );
				
//				static bool first_takeoff_flag = false;
//				if(first_takeoff_flag == false ) {
//					first_takeoff_flag = true;
//					os_delay(0.5);
//				}
//				else  {
//					os_delay(3);
//				}
				os_delay(3);
				
				//读取模式配置
				ModeFuncCfg MFunc_cfg;
				ReadParamGroup( "MFunc", (uint64_t*)&MFunc_cfg, 0 );
				
				ModeMsg msg;
				msg.cmd_type = 2;
				msg.cmd = 3;		
				msg.params[0] = MFunc_cfg.openmv_takeoff_height[0];
				current_position_z = (int)(MFunc_cfg.openmv_takeoff_height[0] * 100);
				process_ctrl->state = 1;
				SendMsgToMode( msg, 1 );
				return 0;
				//break;
			}
			case 1: {
				uint32_t event =  xEventGroupWaitBits( polygonEvents, (1<<0), pdTRUE, pdFALSE, 1 );
				if( (event & (1<<0)) == (1<<0) ){
					process_ctrl->state = 0;
					xEventGroupClearBits( polygonEvents, (1<<0) );
					return 1;
				}else{
					return 0;
				}
			}
			default:{
				return 1;
			}
		}			
		
		
//		ModeMsg msg1;
//		msg1.cmd = MAV_CMD_COMPONENT_ARM_DISARM;
//		msg1.params[0] = 1;
//		SendMsgToMode( msg1, 0 );
//		os_delay(3);
//		
//		ModeMsg msg;
//		msg.cmd_type = 2;
//		msg.cmd = 3;			
//		SendMsgToMode( msg, 0 );
//		vTaskSuspend(Block_Task_Ctrl.task_handle);
//		os_delay(0.01);
//		process_ctrl->state = 0;
//		return 1;
	}else if(process_ctrl->arg_all == 2){
		return 1;
	}else if(process_ctrl->arg_all == 3){
		return 1;
	}else if(process_ctrl->arg_all == 4){	
		return 1;
	}else if(process_ctrl->arg_all == 5){	//降落
		switch(process_ctrl->state) {
			case 0: {
				current_position_z = 0;
				ModeMsg msg;
				msg.cmd_type = 2;
				msg.cmd = 4;			
				SendMsgToMode( msg, 0 );
				process_ctrl->state = 1;
				return 0;
				//break;
			}
			case 1: {
				uint32_t event =  xEventGroupWaitBits( polygonEvents, (1<<0), pdTRUE, pdFALSE, 1 );
				if( (event & (1<<0)) == (1<<0) ){
					process_ctrl->state = 0;
					xEventGroupClearBits( polygonEvents, (1<<0) );
					os_delay(5);
					return 1;
				}else{
					return 0;
				}
			}
			default:{
				return 1;
			}
		}			
		
//		ModeMsg msg;
//		msg.cmd_type = 2;
//		msg.cmd = 4;			
//		SendMsgToMode( msg, 0 );
//		vTaskSuspend(Block_Task_Ctrl.task_handle);
//		os_delay(0.01);
//		process_ctrl->state = 0;
//		return 1;
	}
	return 0;
}





/* 播放音乐 */
int  Block_Car_Player(Block_Process_ctrl_t *process_ctrl,int progress){
	#if 0
	switch(process_ctrl->state){
	   case(0):{
		   music_select(process_ctrl->arg_all, progress);
		   process_ctrl->state = 1;
		   break;
	   }
	   case(1):{
		   if(music_is_finsh() == 1){
			   process_ctrl->state = 2;
		   }
		   break;
	   }
	   case(2):{
		   //Buzzer_Music_Stop();
			process_ctrl->state = 0;
			return 1;
	   }
   }
	#endif
	return 1;
}



/* 阻塞条件判断 */
int Block_Obstruct(Block_Process_ctrl_t *process_ctrl){
	switch(process_ctrl->state){
		case(0):{
			process_ctrl->condition_flag &= ~(0x01<<process_ctrl->arg_all);
			//*finsh_flag = 0;
			process_ctrl->state = 1;
			break;
		}
		case(1):{
			if(process_ctrl->condition_flag & (0x01<<process_ctrl->arg_all)){
				process_ctrl->state = 2;
			}
			break;
		}
		case(2):{
			process_ctrl->state = 0;
			process_ctrl->condition_flag &= ~(0x01<<process_ctrl->arg_all);
			return 1;
		}
	}
	return 0;
}








/* 延时函数 */
int Block_Car_Delay(Block_Process_ctrl_t *process_ctrl){
	switch(process_ctrl->state){
		case(0):{
			process_ctrl->delay = xTaskGetTickCount(); 
			process_ctrl->state = 1;
			break;
		}
		case(1):{
			if(xTaskGetTickCount()-process_ctrl->delay >= process_ctrl->arg_all*1000){
				process_ctrl->state = 2;
			}
			break;
		}
		case(2):{
			process_ctrl->state = 0;
			return 1;
		}
	}
	return 0;
}









/* 发送的次数 */
/* 这个函数是多机通信的动作，没有相关功能直接return1即可 */
int Block_Car_Send_Msg(Block_Process_ctrl_t *process_ctrl){
	int cnt = 0;
//	switch(process_ctrl->state){
//		case(0):{
//			process_ctrl->delay = 0;
//			process_ctrl->state = 1;
//			process_ctrl->cnt = 0;
//			break;
//		}
//		case(1):{
//			if(millis() - process_ctrl->delay >20){
//				process_ctrl->delay = millis();
//my_lab1:				
//				if(send_car_msg(process_ctrl->arg_all-1)<0){
//					if(cnt<4){
//						cnt++;
//						goto my_lab1;
//					}else{
//						//printf("send failed\r\n");
//						process_ctrl->state = 2;
//					}
//				}else{
//					/* 发送多次 */
//					//printf("send success %d\r\n",*resend_num);
//					(process_ctrl->cnt) ++;
//				}
//			}
//			if(process_ctrl->cnt>=3){
//				process_ctrl->state = 2;
//			}
//			break;
//		}
//		case(2):{
//			process_ctrl->state = 0;
//			return 1;
//		}
//	}
	return 1;
}








int Block_Car_Recv_Msg(Block_Process_ctrl_t *process_ctrl){
//	switch(process_ctrl->state){
//		case(0):{
//			/*先清空消息*/
//			set_car_msg(process_ctrl->arg_all-1,0);
//			process_ctrl->state = 1;
//			break;
//		}
//		case(1):{
//			if(get_car_msg(process_ctrl->arg_all-1) == 1){
//				process_ctrl->state = 2;
//				/*接收到消息*/
//			}
//			break;
//		}
//		case(2):{
//			process_ctrl->state = 0;
//			return 1;
//		}
//	}
	return 1;
}





static int led_init_flag = 0;

void Block_Led_On(){
	ModeMsg msg;
	msg.cmd_type = 2;
	msg.cmd = 1;
	msg.params[0] = Block_Eyes_Ctrl.r / 2.55f;
	msg.params[1] = Block_Eyes_Ctrl.g / 2.55f;
	msg.params[2] = Block_Eyes_Ctrl.b / 2.55f;
	setLedManualCtrl(msg.params[0], msg.params[1], msg.params[2], false, 0 );
	
	//SendMsgToMode( msg, 1 );
}


void Block_Led_Off(){
	ModeMsg msg;
	msg.cmd_type = 2;
	msg.cmd = 2;
	setLedManualCtrl(0, 0, 0, false, 0 );
	//SendMsgToMode( msg, 1 );
}



int Block_Eyes_Set_Color(uint8_t r,uint8_t g, uint8_t b){
	Block_Eyes_Ctrl.r = r;
	Block_Eyes_Ctrl.g = g;
	Block_Eyes_Ctrl.b = b;
	Block_Led_On();
	return 0;
}






int  Block_Car_Blink(Block_Process_ctrl_t *process_ctrl){
	switch(	process_ctrl->state){
		case(0):{
		  	process_ctrl->delay = xTaskGetTickCount();
			process_ctrl->state = 1;
			process_ctrl->cnt = 0;
		   	break;
	   	}
	   	case(1):{
			if((xTaskGetTickCount() - process_ctrl->delay) > 350){
            	process_ctrl->delay = xTaskGetTickCount();
				if((process_ctrl->cnt)%3 == 0){
	                Block_Led_Off();
	            }else if((process_ctrl->cnt)%3 == 1){
	            	Block_Led_On();
	            }else{
	            	Block_Led_On();
	            }
	           process_ctrl->cnt++;
	            if((process_ctrl->cnt)>=3*process_ctrl->arg_all){
	                process_ctrl->state = 0;
	               	return 1;
	            }
			}
			break;
	   	}
	}
	return 0;
}









void Block_Stop_All_Action(void){
	/* 悬停 */
	ModeMsg msg;
	msg.cmd_type = 2;
	msg.cmd = 0;			
	SendMsgToMode( msg, 1 );
}
