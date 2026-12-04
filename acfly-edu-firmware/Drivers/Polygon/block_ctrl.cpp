#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "ser_pro_task.hpp"
#include "server_protocol.hpp"
#include "block_ctrl.hpp"
#include "block_ctrl_dev.hpp"
#include "condition_and_event.hpp"
#include "FreeRTOS.h"

#include "ControlSystem.hpp"


/* 这里是指令逻辑控制的核心，一般不需要怎么修改，所有动作在block_ctrl_dev.c文件里面填充 */
Process_Task_Ctrl_t Block_Task_Ctrl;
Block_Fun_Ord_t funtion_tab[5]={0};


int block_imu_shake(void *arg){
	#if 0
	//printf("pz_studio imu_shake\r\n");
	if(imu_is_shake()){
		return 1;
	}
	#endif
	//if(get_kxjt2_1009_shake()==1){
	//	return 1;
	//}
	return 0;
}





int block_inf(void *arg){
	#if 1
	if(get_distance_state() == 1){
		return 1;
	}
	#endif
	//if(Get_Infrared_Flag()==1){
	//	return 1;
	//}
	return 0;
}





int block_r_color(void *arg){
	#if 0
	if(get_sensor_color() == SENSOR_R_COLOR){
		return 1;
	}
	#endif
	return 0;
}



int block_g_color(void *arg){
	#if 0
	if(get_sensor_color() == SENSOR_G_COLOR){
		return 1;
	}
	#endif
	return 0;
}







int block_b_color(void *arg){
	#if 0
	if(get_sensor_color() == SENSOR_B_COLOR){
		return 1;
	}
	#endif
	return 0;
}






int block_microphone(void *arg){
	#if 0
	if(gpio_get_level(GPIO_NUM_34) == 1){
		return 1;
	}
	#endif
	return 0;
}





int block_cmd_continue_arg(uint8_t *cmd){
	switch(*cmd){
		case(0):{
			return 1;
		}
		case(1):{
			return 1;
		}
		case(2):{
			return 1;
		}
		case(3):{
			return 1;
		}
		case(4):{
			return 1;
		}
		case(5):{
			/* 舵机右转 */
			//break;
			return 1;
		}
		case(6):{
			/* 复位舵机 */
			//break;
			return 0;
		}
		case(7):{
			/* GPIO口操作 */
			//break;
			return 1;
		}
		case(8):{
			/* 按喇叭 */
			//break;
			return 1;
		}
		case(9):{
			/* 保留 */
			//break;
			return 0;
		}
		case(10):{
			/* 保留 */
			//break;
			return 0;
		}
		case(11):{
			/* 播放语音 */
			//break;
			uint16_t len = cmd[1]<<8|cmd[2];
			return len;
		}
		case(12):{
			/* 有次数循环 */
			//break;
			
			return 1;
		}
		case(13):{
			/* 无限循环 */
			//break;
			return 0;
		}
		case(14):{
			/* 循环结束 */
			//break;
			return 0;
		}
		case(15):{
			/* 播放音乐 */
			//break;
			return 1;
		}
		case(16):{
			/* 眨眼睛 */
			//break;
			return 1;
		}
		case(17):{
			/* 条件判断起始 */
			//break;
			return 1;
		}
		case(18):{
			/* 条件判断结束 */
			//break;
			return 0;
		}
		case(19):{
			/* 延时 */
			//break;
			return 1;
		}
		case(20):{
			/* 发送消息 */
			//break;
			return 1;
		}
		case(21):{
			/* 接收消息 */
			//break;
			return 1;
		}
		case(22):{
			/* 左移(不支持) */
			//break;
			return 1;
		}
		case(23):{
			/* 右移(不支持) */
			//break;
			return 1;
		}
		case(24):{
			/* 上升(不支持) */
			//break;
			return 1;
		}
		case(25):{
			/* 下降(不支持) */
			//break;
			return 1;
		}
		case(26):{
			/* 云台左转 */
			//break;
			return 1;
		}
		case(27):{
			/* 云台右转 */
			//break;
			return 1;
		}
		case(28):{
			/* 云台上转 */
			//break;
			return 1;
		}
		case(29):{
			/* 云台下转 */
			//break;
			return 1;
		}
		case(30):{
			/* 开炮 */
			//break;
			return 0;
		}
		case(31):{
			/* 循环直到，带1个参数 */
			return 1;
		}
		case(32):{
			/* 速度控制 */
			return 3;
		}
		case(39):{
			/* 速度控制 */
			return 0;
		}
        case(40):{
			return 1;
		}
	}
	return 0;
}









void Block_Set_Condition_Table(void){
	Set_Condition_Fun_Tab (NULL,CONDITION_NULL);
	Set_Condition_Fun_Tab(block_inf,CONDITION_INFRERED);
	Set_Condition_Fun_Tab(block_imu_shake,CONDITION_IMU);
	Set_Condition_Fun_Tab(block_r_color,CONDITION_R_COLOR);
	Set_Condition_Fun_Tab(block_g_color,CONDITION_G_COLOR);
	Set_Condition_Fun_Tab(block_b_color,CONDITION_B_COLOR);
	Set_Condition_Fun_Tab(block_microphone,CONDITION_MIC);
}











int Init_Block_Cmd_List(void){
	return 0;
}







/*  */
Block_Motor_Ctrl motor_stack;
Block_Process_ctrl_t process_ctrl;
void block_while_process(uint8_t *cmd_buf,int buf_len,int loop_cnt,Process_Condition_List_t *condition_list){
	int16_t cond_num; 
	int cond_num_cnt=0;
	int cmd_cnt = 0;
	uint8_t arg_len = 0;
//	Block_Motor_Ctrl motor_stack;
//	Block_Process_ctrl_t process_ctrl;
	uint16_t loop_until_ctrl = 0;
	uint8_t loop_until_flag = 0;
	memset(&process_ctrl,0, sizeof(Block_Process_ctrl_t));
	memset(&motor_stack,0,sizeof(Block_Motor_Ctrl));
	cond_num = set_condition_list(cmd_buf,buf_len,condition_list);
	//printf("<");
	//for(int j=0; j<buf_len; j++){
	//	printf("%x,",cmd_buf[j]);
	//}
	//printf(">\r\n");
	
	if((loop_cnt&0xf0000000) && (loop_cnt!=0xffffffff)){
		uint16_t calc_temp = (loop_cnt&0x7fff);
		loop_until_ctrl = calc_temp;
		/* 当前层有该条件判断 */
		int tmp_ret = check_current_level_condition(condition_list,(loop_until_ctrl&0x7f),cond_num);
		if(tmp_ret){
			loop_until_ctrl |=0x8000;
		}
	}
	while(loop_cnt && (loop_until_flag==0)){
		cmd_cnt =0;
		process_ctrl.state = 0;
		
		do{
			if(((loop_until_ctrl&0x8000) == 0) && ((loop_until_ctrl&0x7fff))!=0){
				Cond_And_Event_Fun_t loop_fun = Get_Condition_Fun_Tab(loop_until_ctrl&0x7f);
				if(loop_fun != NULL){
					if(loop_fun(NULL)){
						loop_until_flag = 0;
					}else{
						loop_until_flag = 1;
					}
				}
			}
			
			if(cond_num > 0){
				Process_Condition_t *condition =	get_condition_from_list(cond_num_cnt%cond_num,condition_list);
				cond_num_cnt = cond_num_cnt>=cond_num? 0: cond_num_cnt+1;
				if(condition != NULL && condition->fun!=NULL){
					/* 调用相应的函数,判断该条件是否成立 */
					if(condition->fun(NULL)){
						/* 条件判断成立 */
						/* 递归调用函数，处理 */
						//printf("success condition fun\r\n");
						/* 音乐在播放则停止播放 */
						//int progress;
						//int track;
						//int music_play_flag = -1;
						//music_play_flag = music_get_progres(&track,&progress);
						//if(music_play_flag == 0){
						//	music_stop();
						//}
						/* 这里要将硬件停止，将数据压入栈 */
						/* 无人机悬停动作 */
//						UVA_Hovering(1);	
						Block_Stop_All_Action();
						/*条件判断成立，无人机悬停*/
						/* 条件成立，需要将对应条件， */
						process_ctrl.condition_flag |= (0x01 << condition->cond_type);
						/* 外层循环直到的条件的语句块里面包含相同的条件判断 */
						if(loop_until_ctrl&0x8000){
							if((loop_until_ctrl &0x7fff) ==condition->cond_type){
								loop_until_flag = 0;
							}else{
								loop_until_flag = 1;
							}
						}
						Block_Led_On();
						
condition_try_again:
						block_while_process(condition->cmd_buf,condition->buf_len,1,condition_list);
						if(condition->fun(NULL)){
							goto condition_try_again;
						}
						
						/* 恢复音乐播放,音乐部分的直接注释掉了,需要打开即可 */
						//if(music_play_flag == 0){
							//process_ctrl.state = 0;
							//process_ctrl.arg_all = track;
							//Block_Car_Player(&process_ctrl,progress);
						//}
					}
				} 
			}
			if(buf_len>0){
				arg_len = block_cmd_continue_arg(cmd_buf+cmd_cnt);
				switch(cmd_buf[cmd_cnt]){
					case(0):{
						/* 电机前进 */
						
						//if(cmd_buf[cmd_cnt+1]==5){
						//	process_ctrl.arg_all = 20*1000;
						//}else{
							process_ctrl.arg_all = cmd_buf[cmd_cnt+1];
						//}
						if(Block_Car_Advance(&process_ctrl,&motor_stack)){
							//printf("motor advance\r\n");
							cmd_cnt = cmd_cnt+arg_len+1;
							process_ctrl.state = 0;
						}
						break;
					}
					case(1):{
						//if(cmd_buf[cmd_cnt+1]==5){
						//	process_ctrl.arg_all = 20*1000;
						//}else{
							process_ctrl.arg_all = cmd_buf[cmd_cnt+1];
						//}
						if(Block_Car_Retreat(&process_ctrl,&motor_stack)){
							//printf("motor retreat\r\n");
							cmd_cnt = cmd_cnt+arg_len+1;
							process_ctrl.state = 0;
						}
						/* 电机后退 */
						break;
					}
					case(2):{
						process_ctrl.arg_all = cmd_buf[cmd_cnt+1];
						if(Block_Turn_Left_Angle(&process_ctrl,&motor_stack)){
							cmd_cnt = cmd_cnt+arg_len+1;
							process_ctrl.state = 0;
						}
						/* 左转 */
						break;
					}
					case(3):{
						process_ctrl.arg_all = cmd_buf[cmd_cnt+1];
						if(Block_Turn_Right_Angle(&process_ctrl,&motor_stack)){
							cmd_cnt = cmd_cnt+arg_len+1;
							process_ctrl.state = 0;
						}
						/* 右转 */
						break;
					}
					case(4):{
						/* 舵机左转 */
						process_ctrl.arg.arg1 = cmd_buf[cmd_cnt+1];
						process_ctrl.arg.arg2 = 1;
						if(Block_Servo_Turn(&process_ctrl)){
							cmd_cnt = cmd_cnt+arg_len+1;
							process_ctrl.state = 0;
						}
						break;
					}
					case(5):{
						process_ctrl.arg.arg1 = cmd_buf[cmd_cnt+1];
						process_ctrl.arg.arg2 = 2;
						if(Block_Servo_Turn(&process_ctrl)){
							cmd_cnt = cmd_cnt+arg_len+1;
							process_ctrl.state = 0;
						}
						/* 舵机右转 */
						break;
					}
					case(6):{
						process_ctrl.arg.arg1 = 90;
						process_ctrl.arg.arg2 = 0;
						if(Block_Servo_Turn(&process_ctrl)){
							cmd_cnt = cmd_cnt+arg_len+1;
							process_ctrl.state = 0;
						}
						/* 复位舵机 */
						break;
					}
					case(7):{
						process_ctrl.arg_all =  cmd_buf[cmd_cnt+1];
						Block_Gpio_Ctrl(&process_ctrl);
						cmd_cnt = cmd_cnt+arg_len+1;
						process_ctrl.state = 0;
						/* GPIO口操作 */
						break;
					}
					case(8):{
						process_ctrl.arg_all = cmd_buf[cmd_cnt+1];
						if(Block_Car_Trumpet(&process_ctrl)){
							cmd_cnt = cmd_cnt+arg_len+1;
							process_ctrl.state = 0;
						}
						/* 按喇叭 */
						break;
					}
					case(9):{
						cmd_cnt = cmd_cnt+arg_len+1;
						process_ctrl.state = 0;
						/* 保留 */
						break;
					}
					case(10):{
						cmd_cnt = cmd_cnt+arg_len+1;
						process_ctrl.state = 0;
						/* 保留 */
						break;
					}
					case(11):{
						cmd_cnt = cmd_cnt+arg_len+1;
						process_ctrl.state = 0;
						/* 播放语音 */
						break;
					}
					case(12):{
						uint16_t tmp = cmd_buf[cmd_cnt+1];
						int loop_arg_len = get_cmd_loop_end(&cmd_buf[cmd_cnt+2],buf_len-cmd_cnt-2);
						/* 递归处理条件循环 */
						block_while_process(&cmd_buf[cmd_cnt+2],loop_arg_len,tmp,condition_list);
						//cmd_cnt = cmd_cnt+3+arg_len+1; 
						cmd_cnt = cmd_cnt+arg_len+1+loop_arg_len;
						process_ctrl.state = 0;
						/* 有次数循环 */
						break;
					}
					case(13):{
						int loop_arg_len = get_cmd_loop_end(&cmd_buf[cmd_cnt+1],buf_len-cmd_cnt-1);
						/* 递归处理条件循环 */
						block_while_process(&cmd_buf[cmd_cnt+1],loop_arg_len,0xffffffff,condition_list);
						cmd_cnt = cmd_cnt+arg_len+1+loop_arg_len;
						process_ctrl.state = 0;
						
						/* 无限循环 */
						break;
					}
					case(31):{
						/* 循环直到 */
						uint16_t tmp = cmd_buf[cmd_cnt+1];
						int loop_arg_len = get_cmd_loop_end(&cmd_buf[cmd_cnt+2],buf_len-cmd_cnt-2);
						/* 递归处理条件循环 */
						//printf("loop_arg_len = %d\r\n",loop_arg_len);
						block_while_process(&cmd_buf[cmd_cnt+2],loop_arg_len,0xf0000000|tmp,condition_list);
						cmd_cnt = cmd_cnt+arg_len+1+loop_arg_len;
						process_ctrl.state = 0;
						break;
					}
					case(14):{
						cmd_cnt = cmd_cnt+arg_len+1;
						process_ctrl.state = 0;
						/* 循环结束 */
						break;
					}
					case(15):{
						process_ctrl.arg_all = cmd_buf[cmd_cnt+1];
						if(Block_Car_Player(&process_ctrl,0)){
							cmd_cnt = cmd_cnt+arg_len+1;
							process_ctrl.state = 0;	
						}
						/* 播放音乐 */
						break;
					}
					case(16):{
						/* 眨眼睛 */
						process_ctrl.arg_all = cmd_buf[cmd_cnt+1];
						if(1 <= process_ctrl.arg_all && process_ctrl.arg_all <= 5){
							if(Block_Car_Blink(&process_ctrl)){
								cmd_cnt = cmd_cnt+arg_len+1;
								process_ctrl.state = 0;
							}
						}else {
							switch(process_ctrl.arg_all){
								case(0x81):{
									Block_Eyes_Set_Color(255,0,0);
									break;
								}
								case(0x82):{
									Block_Eyes_Set_Color(0,255,0);
									break;
								}
								case(0x83):{
									Block_Eyes_Set_Color(0,0,255);
									break;
								}
							}
							cmd_cnt = cmd_cnt+arg_len+1;
							process_ctrl.state = 0;
						}
						break;
					}
					case(17):{
						/* 条件判断起始 */
						int condition_len = get_condition_cmd_len(condition_list,cmd_buf[cmd_cnt+1],cond_num);
						cmd_cnt = cmd_cnt+arg_len+1+condition_len;
						process_ctrl.state = 0;
						break;
					}
					case(18):{
						/* 条件判断结束 */
						cmd_cnt = cmd_cnt+arg_len+1;
						process_ctrl.state = 0;
						break;
					}
					case(19):{
						/* 延时 */
						if(cmd_buf[cmd_cnt+1] & 0x80){
							int tmp_ret = check_current_level_condition(condition_list,(cmd_buf[cmd_cnt+1]&0x7f),cond_num);
							if(tmp_ret){
								/* 当前层有该阻塞的条件判断 */
								process_ctrl.arg_all = cmd_buf[cmd_cnt+1]&0x7f;
								if(Block_Obstruct(&process_ctrl)){
									cmd_cnt = cmd_cnt+arg_len+1;
									process_ctrl.state = 0;
								}
							}else{
								/* 当前层没有该阻塞的条件判断 */
								Cond_And_Event_Fun_t obstruct_fun = Get_Condition_Fun_Tab(cmd_buf[cmd_cnt+1]&0x7f);
								if(obstruct_fun != NULL){
									if(obstruct_fun(NULL)){
										cmd_cnt = cmd_cnt+arg_len+1;
										process_ctrl.state = 0;
									}
								}
							}
						}else{
							/*  时间延时 */
							process_ctrl.arg_all = cmd_buf[cmd_cnt+1];
							if(Block_Car_Delay(&process_ctrl)){
								cmd_cnt = cmd_cnt+arg_len+1;
								process_ctrl.state = 0;
							}
						}
						break;
					}
					case(20):{
						/* 发送消息 */
						process_ctrl.arg_all = cmd_buf[cmd_cnt+1];
						if(Block_Car_Send_Msg(&process_ctrl)){
							cmd_cnt = cmd_cnt+arg_len+1;
							process_ctrl.state = 0;
						}
						break;
					}
					case(21):{
						/* 接收消息 */
						process_ctrl.arg_all = cmd_buf[cmd_cnt+1];
						if(Block_Car_Recv_Msg(&process_ctrl)){
							cmd_cnt = cmd_cnt+arg_len+1;
							process_ctrl.state = 0;
						}
						break;
					}
					case(22):{
						/* 左移(不支持) */
						//if(cmd_buf[cmd_cnt+1]==5){
						//	process_ctrl.arg_all = 20*1000;
						//}else{
						process_ctrl.arg_all = cmd_buf[cmd_cnt+1];
						//}
						if(Block_Move_Left(&process_ctrl,&motor_stack)){
							//printf("motor retreat\r\n");
							cmd_cnt = cmd_cnt+arg_len+1;
							process_ctrl.state = 0;
						}
						/* 电机后退 */
						break;
					}
					case(23):{
						/* 左移(不支持) */
						//if(cmd_buf[cmd_cnt+1]==5){
						//	process_ctrl.arg_all = 20*1000;
						//}else{
						process_ctrl.arg_all = cmd_buf[cmd_cnt+1];
						//}
						if(Block_Move_Right(&process_ctrl,&motor_stack)){
							//printf("motor retreat\r\n");
							cmd_cnt = cmd_cnt+arg_len+1;
							process_ctrl.state = 0;
						}
						/* 电机后退 */
						break;
					}
					case(24):{
						/* 左移(不支持) */
						//if(cmd_buf[cmd_cnt+1]==5){
						//	process_ctrl.arg_all = 20*1000;
						//}else{
						process_ctrl.arg_all = cmd_buf[cmd_cnt+1];
						//}
						if(Block_Move_Up(&process_ctrl,&motor_stack)){
							//printf("motor retreat\r\n");
							cmd_cnt = cmd_cnt+arg_len+1;
							process_ctrl.state = 0;
						}
						/* 电机后退 */
						break;
					}
					case(25):{
						/* 左移(不支持) */
						//if(cmd_buf[cmd_cnt+1]==5){
						//	process_ctrl.arg_all = 20*1000;
						//}else{
						process_ctrl.arg_all = cmd_buf[cmd_cnt+1];
						//}
						if(Block_Move_Down(&process_ctrl,&motor_stack)){
							//printf("motor retreat\r\n");
							cmd_cnt = cmd_cnt+arg_len+1;
							process_ctrl.state = 0;
						}
						/* 电机后退 */
						break;
					}
					case(26):{
						/* 下降(不支持) */
						cmd_cnt = cmd_cnt+arg_len+1;
						process_ctrl.state = 0;
						break;
					}
					case(27):{
						/* 下降(不支持) */
						cmd_cnt = cmd_cnt+arg_len+1;
						process_ctrl.state = 0;
						break;
					}
					case(28):{
						/* 下降(不支持) */
						cmd_cnt = cmd_cnt+arg_len+1;
						process_ctrl.state = 0;
						break;
					}
					case(29):{
						/* 下降(不支持) */
						cmd_cnt = cmd_cnt+arg_len+1;
						process_ctrl.state = 0;
						break;
					}
					case(30):{
						/* 下降(不支持) */
						cmd_cnt = cmd_cnt+arg_len+1;
						process_ctrl.state = 0;
						break;
					}
					case(32):{
						process_ctrl.arg.arg1 = cmd_buf[cmd_cnt+1];
						process_ctrl.arg.arg2 = cmd_buf[cmd_cnt+2];
						process_ctrl.arg.arg3 = cmd_buf[cmd_cnt+3];
						//Block_Car_Motor_Speed(&process_ctrl);
						cmd_cnt = cmd_cnt+arg_len+1;
						process_ctrl.state = 0;
						break;
					}
					case(33):{
						
						break;
					}
					case(34):{
						cmd_cnt = cmd_cnt+arg_len+1;
						process_ctrl.state = 0;
						break;
					}
					case(35):{
						cmd_cnt = cmd_cnt+arg_len+1;
						process_ctrl.state = 0;
						break;
					}
					case(36):{
						cmd_cnt = cmd_cnt+arg_len+1;
						process_ctrl.state = 0;
						break;
					}
                    case(39):{
						/* 搜索指令 */
						process_ctrl.arg_all = cmd_buf[cmd_cnt+1];
						//}
						if(Block_Souch_Qr(&process_ctrl,&motor_stack)){
							//printf("motor retreat\r\n");
							cmd_cnt = cmd_cnt+arg_len+1;
							process_ctrl.state = 0;
						}
						/* 电机后退 */
						break;
					}
                    case(40):{
						process_ctrl.arg_all = cmd_buf[cmd_cnt+1];
						
						block_while_process(funtion_tab[process_ctrl.arg_all-1].fun_cmd,funtion_tab[process_ctrl.arg_all-1].cmd_len,1,condition_list);
						cmd_cnt = cmd_cnt+arg_len+1;
						process_ctrl.state = 0;
						break;
					}
				}
			}
			vTaskDelay(1);
		}while((cmd_cnt<buf_len) && (loop_until_flag==0));
		if(!(loop_cnt&0xf0000000)){
			loop_cnt--;
		}
		vTaskDelay(1);
		
	}
	for(int i=0;i<cond_num;i++){
		free_single_condition(condition_list);
	}
	Block_Stop_All_Action();
}






void block_ctrl_task(void *arg){
	Process_Generial_Cmd_t *cmd_ctrl = & generial_cmd;
	int generial_sucess=0;
	/* 计算条件判断的个数 */
	int generial_cond_len = get_condition_num(cmd_ctrl->cmd_buf,cmd_ctrl->cmd_len);
	/* 7、给普通的指令的条件判断分配内存 */
	if(generial_cond_len>0){
		generial_sucess = Condition_List_Head_Init(&condition_list_h[GENERIAL_LIST_TYPE],generial_cond_len);
	}
	if(generial_sucess == 0)
		block_while_process(cmd_ctrl->cmd_buf,cmd_ctrl->cmd_len,1,&condition_list_h[GENERIAL_LIST_TYPE]);
	/* 释放内存 */
	free_condition(&condition_list_h[GENERIAL_LIST_TYPE]);
	Condition_List_Head_DeInit(&condition_list_h[GENERIAL_LIST_TYPE]);
	Block_Task_Ctrl.create_flag  = 0;
	vTaskDelete(NULL);
	
}





/* block_ctrl.c是指令逻辑控制的核心，一般不需要怎么修改，所有动作在block_ctrl_dev.c文件里面填充 */

void Parser_Block_Cmd(uint8_t *cmd_list,uint32_t len){
	cond_and_event_pro_t pro_num = {13,12,31,14,17,18,254,255};
	if(Block_Task_Ctrl.create_flag == 1){
		if(Block_Task_Ctrl.task_handle != NULL){
			vTaskDelete(Block_Task_Ctrl.task_handle);
		}
		Block_Task_Ctrl.create_flag  = 0;
	}
	Block_Stop_All_Action();
	
	Block_Set_Condition_Table();
	Set_Arg_Len_Fun(block_cmd_continue_arg);
	/* 设置协议的条件起始结束命令 */
	Set_Cond_Event_Pro_Num(pro_num);
	/*  */
	//printf("");
	//printf("cmd_len = %d,cmd<",len);
	//for(int i=0; i<len; i++){
	//	printf("%d,",cmd_list[i]);
	//}
	//printf(">\r\n");
	if(cmd_list != NULL && len>0){
		int sucess_flag = Generial_Cmd_Init(&generial_cmd,len);
		if(sucess_flag == 0){
			/* 获取命令列表 */
			//printf("cmd init success");
			Get_Generial_Cmd(cmd_list,len,&generial_cmd);
			/* 创建任务 */
			if(Block_Task_Ctrl.create_flag == 0){
				int ret = xTaskCreate( block_ctrl_task , "generial_task", 1024*5, NULL, 1, &(Block_Task_Ctrl.task_handle));
				if(ret == pdPASS){
					//printf("create cmd task success\r\n");
					Block_Task_Ctrl.create_flag = 1;
				}
			}
		}
	}
	return ;
}




void Parser_Block_Funtion(uint8_t * cmd_list, uint32_t len){
	/* 前量字节为总长度 */
	if(len>0){
		int len_cnt = 0;
		for(int i=0; i<5;i++){
			funtion_tab[i].cmd_len = cmd_list[len_cnt];
			//len_cnt++;
			memcpy(funtion_tab[i].fun_cmd,cmd_list+len_cnt+1,funtion_tab[i].cmd_len);
			len_cnt+=funtion_tab[i].cmd_len+1;
		}
		//Block_Fun_Ord_Print();
	}
}



void car_stop_all(void){
	if(Block_Task_Ctrl.create_flag == 1){
		if(Block_Task_Ctrl.task_handle != NULL){
			vTaskDelete(Block_Task_Ctrl.task_handle);
		}
		Block_Task_Ctrl.create_flag  = 0;
	}
	Block_Stop_All_Action();
	free_condition(&condition_list_h[GENERIAL_LIST_TYPE]);
	Generial_Cmd_DeInit(&generial_cmd);
	Condition_List_Head_DeInit(&condition_list_h[GENERIAL_LIST_TYPE]);
	
}


