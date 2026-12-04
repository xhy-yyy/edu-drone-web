#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "ser_pro_task.hpp"
#include "server_protocol.hpp"
#include "potocol_aes_crypt_ecb.hpp"
/* 小车相关 */
#include "block_ctrl.hpp"
#include "FreeRTOS.h"
#include "task.h"
#include "Commulink.hpp"

#include "Modes.hpp"
#include "drv_Uart8.hpp"
#include "ReceiverBackend.hpp"
#include "MeasurementSystem.hpp"
#include "pzstudio_unpack.hpp"

#include "drv_Uart5.hpp"

Server_Potocal_t g_ser_pro_ctrl;

extern bool first_set_light;
bool is_polygon_connected = false;
static uint32_t esp_log_timestamp(void) {
	return xTaskGetTickCount();
}

void Ctrl_Type_Pack(uint8_t *buf, int len){
	Server_Potocal_t *potocal_ctrl = &g_ser_pro_ctrl;
	if(buf[0]==0x00){
		potocal_ctrl->msg.pack_ord = 0x00;
		potocal_ctrl->msg.ack_type = SER_ACK_OK;
		switch(buf[1]){
			case(0):{
				/* 积木端连接 */
				if(potocal_ctrl->link.link_dev == NO_DEV_LINK){
					potocal_ctrl->link.link_dev = BLOCK_LINK;
					
					/* 连接上执行一次 */
					//setLedMode(LEDMode_Polygon);
					is_polygon_connected = true;
					if(first_set_light){
						if( get_Position_MSStatus() == MS_Ready ){
							setLedManualCtrl(100, 100, 0, false, 0 );
						}	else {
							setLedManualCtrl(100, 0, 0, false, 0 );
						}							
					}
				}
				potocal_ctrl->send_len = 0;
				break;
			}
			case(1):{
				
				if(potocal_ctrl->link.link_dev == NO_DEV_LINK){
					potocal_ctrl->link.link_dev = APP_LINK;
					//red_led_off();
					//blue_led_on();
					/* 手机app连接上时的指示灯颜色 */
//					Cfg_Led(0,0,255);
				}
				/* 将数据包提交给上层处理 */
				PZStudio_unpack(&buf[2],len-2);
				/* 获取小车的身份信息 */
				//uint32_t snesor_data =0;
				///printf(" inf = %d\r\n",snesor_data);
				//potocal_ctrl->send_buf[0] = potocal_ctrl->assist.identity_info;
				//potocal_ctrl->send_len = 1;
				//potocal_ctrl->send_len += 
				//memcpy(potocal_ctrl->send_buf+1,&snesor_data,4);
				//potocal_ctrl->send_buf[5] = 0;
				//potocal_ctrl->send_buf[6] = (uint8_t)potocal_ctrl->assist.bat_val;
				/* 获取当前的设备名字 */
				//potocal_ctrl->send_buf[7] = potocal_ctrl->assist.dev_name_len;
				//memcpy(potocal_ctrl->send_buf+8,potocal_ctrl->assist.name,potocal_ctrl->assist.dev_name_len);
				//potocal_ctrl->send_len = potocal_ctrl->assist.dev_name_len+8;
				
				/* app 连接小车的时候这里需要返回电量值 */
				break;
			}
			case(2):{
				/* 这里种模式为设计参数模式，忽略即可 */
				if(potocal_ctrl->link.link_dev == NO_DEV_LINK){
					potocal_ctrl->link.link_dev = ACTIVATE_LINK;
					
					//red_led_off();
					//blue_led_on();
					//Cfg_Led(0,0,255);
				}
				/* 获取小车的身份信息 */
				potocal_ctrl->send_buf[0] = potocal_ctrl->assist.identity_info;
				potocal_ctrl->send_buf[1] = 0x55;
				potocal_ctrl->send_buf[2] = 0x55;
				/* 获取当前的设备名字 */
				potocal_ctrl->send_buf[3] = potocal_ctrl->assist.dev_name_len;
				memcpy(potocal_ctrl->send_buf+4,potocal_ctrl->assist.name,potocal_ctrl->assist.dev_name_len);
				potocal_ctrl->send_len = potocal_ctrl->assist.dev_name_len+4;
				/* 激活连接指令 */
				break;
			}
			case(3):{
				/* 遥控器连接 */
				if(potocal_ctrl->link.link_dev == NO_DEV_LINK){
					potocal_ctrl->link.link_dev = RC_LINK;
					//red_led_off();
					//blue_led_on();
					//Cfg_Led(0,0,255);
					is_polygon_connected = true;
					if(first_set_light){
						if( get_Position_MSStatus() == MS_Ready ){
							setLedManualCtrl(0, 0, 100, false, 0 );
						}	else {
							setLedManualCtrl(100, 0, 0, false, 0 );
						}							
					}
				}
				break;
			}
			
		}
		/* 响应报文 */
		potocal_ctrl->link.link_time = esp_log_timestamp();
		if(potocal_ctrl->link.link_dev != APP_LINK){
			/* 如果是pzstudio 连接，由上层协议执行返回命令 */
			Ser_Pro_send_ack(potocal_ctrl);
		}
	}else{
		/* 响应报文 */
	}
	
}



static float rc_buf[16];
PolygonMode polygonmode;

void Rc_Recv_Data(uint8_t *buf, int len){
	/* 遥控数据解析 */
	/* buf[0] 为通道1的数据 */
	for(int i = 0; i < len-1; i++)
		rc_buf[i] = 0.3921568627450980392156862745098f * buf[i];
	
//	uint8_t AT_Buff[100];
//	sprintf((char *)&AT_Buff, "rc6 = %.f, rc8 = %.f\r\n", rc_buf[6], rc_buf[8]);
//	Write_Uart5(AT_Buff, strlen((char *)&AT_Buff), -1, -1);
	ReceiverUpdate( "PolygonRC", true, rc_buf, 16, 0.01 );
	polygonmode.control = buf[len-1];
}


void Action_Type_Pack(uint8_t *buf, int len){
	Server_Potocal_t *potocal_ctrl = &g_ser_pro_ctrl;
	/* 小车端需要处理 */
	potocal_ctrl->msg.pack_ord = buf[0];
	potocal_ctrl->msg.ack_type = SER_ACK_OK;

	if(potocal_ctrl->link.link_dev == BLOCK_LINK){
		/* 执行block发给小车的命令小车的 */
		potocal_ctrl->send_len = 0;
		polygonmode.mode = 0;
		polygonmode.control = 2;
		switch(buf[0]){
			case (0):{
				/* 执行小车指令  */
				int cmd_len = buf[1]<<8 | buf[2];
				/* 收到指令后解析参数，并开启一个任务执行指令 */
				Parser_Block_Cmd(buf+3,cmd_len);
				break;
			}
			case(1):{
				/* 停止小车所有动作 */
				car_stop_all();
				break;
			}
            case(4):{
				/* 接收所有定义函数 */
				int cmd_len = buf[1]<<8 | buf[2];
				car_stop_all();
				Parser_Block_Funtion(buf+3,cmd_len);
				break;
			}
			default:
				break;
		}
		Ser_Pro_send_ack(potocal_ctrl);
	//	Write_Uart5((const uint8_t *)"2", 1, -1, -1);
	}else if(potocal_ctrl->link.link_dev == APP_LINK/*||potocal_ctrl->link.link_dev == NO_DEV_LINK*/){
		polygonmode.mode = 2;
		polygonmode.control = 2;
		/* 接收命令数据包 */
		//int cmd_len = buf[1]<<8 | buf[2];
		PZStudio_unpack(&buf[1],16);
	}else if(potocal_ctrl->link.link_dev == RC_LINK){
		polygonmode.mode = 1;
		/* 遥控器发送过来的数据，数据速率比较快，只接收不用响应 */
		switch(buf[0]){
			case(0):{
				Rc_Recv_Data(buf+1,11);
				break;
			}
			default:
				break;
			
		}
	}else{
		
	}
}






























void Server_Pack_Parer(uint8_t *buf, int len){
	Server_Potocal_t *potocal_ctrl = &g_ser_pro_ctrl;
	switch(buf[0]){
		case(0):{
			/* 控制类报文 */
			potocal_ctrl->msg.pack_type = buf[0];
			Ctrl_Type_Pack(buf+1,len-1);
			break;
		}
		case(1):{
			/* 动作类报文 */
			
			potocal_ctrl->msg.pack_type = buf[0];
			Action_Type_Pack(buf+1,len-1);
			
			break;
		}
		default:
			break;
	}
}


int Pz_Studio_ACK(uint8_t *buf, uint16_t len){

	Server_Potocal_t *potocal_ctrl = &g_ser_pro_ctrl;
	potocal_ctrl->send_len = 0;
	if(buf!=NULL && len >=3){
		if(buf[2]==0x71){   /* 响应的是心跳包 */
			potocal_ctrl->msg.pack_type = 0x00;
			potocal_ctrl->msg.pack_ord = 0x00;
			potocal_ctrl->msg.ack_type = SER_ACK_OK;
			
			potocal_ctrl->send_len=1;
			potocal_ctrl->send_buf[0]=potocal_ctrl->assist.identity_info;
		}else{
			potocal_ctrl->msg.pack_type = 0x01;
			potocal_ctrl->msg.pack_ord = 0x00;
			potocal_ctrl->msg.ack_type = SER_ACK_OK;
			
		}
		memcpy(potocal_ctrl->send_buf+potocal_ctrl->send_len,buf,len);
		potocal_ctrl->send_len+=len;
		return Ser_Pro_send_ack(potocal_ctrl);
	}else{
		return -1;
	}
}

//static uint8_t send_Buff[512] = {0};

/* 数据接收的回调函数 */
uint16_t server_recv_cb(uint8_t *buf, uint16_t len){
//	int k = 0;
	
#if 1
	Server_Potocal_t *potocal_ctrl = &g_ser_pro_ctrl;
	if(buf[0] == 0xA5 ){
		if(len>=2){
			if( buf[1] == 0x5A){
				if(len>=4){
					int data_len = buf[2]<<8 | buf[3];
					if(len >= data_len+HEAD_LEN+CHECK_NUM_LEN){
						/* 接收到数据帧，重置时间 */
			#if 1
						potocal_ctrl->assist.time_out = esp_log_timestamp();
						/* 进行Crc校验 */
						potocal_ctrl->crc16_num  = (buf[data_len+HEAD_LEN+CHECK_NUM_LEN-2] <<8) | buf[data_len+HEAD_LEN+CHECK_NUM_LEN-1] ;
						uint16_t cnt_crc = my_crc16(buf, data_len+HEAD_LEN, 1);

						if(potocal_ctrl->crc16_num == cnt_crc){
							potocal_ctrl->recv_len= data_len;
							/* 解密 */
							if(Pot_Aes_Ecb_Decrypt(buf+HEAD_LEN,data_len,potocal_ctrl->recv_buf)<0){
			//					printf("Decrypt error\r\n");
//								sprintf((char *)&send_Buff, "Decrypt error\r\n");
//								Write_Uart5((const uint8_t *)send_Buff, strlen((char *)&send_Buff), -1, -1);
						//		k = 5;
							}else{

								uint16_t plaintext_len = potocal_ctrl->recv_buf[0] << 8 | potocal_ctrl->recv_buf[1];
								Server_Pack_Parer(potocal_ctrl->recv_buf+2,plaintext_len);
							}
						}else{
//			//				printf("crc error\r\n");
//							sprintf((char *)&send_Buff, " len = %d, crc = %x, cntcrc = %x buf<",  len, potocal_ctrl->crc16_num, cnt_crc);
//							
//					//		sprintf((char *)&send_Buff, "crc error\r\n");
//							Write_Uart8((const uint8_t *)send_Buff, strlen((char *)&send_Buff), -1, -1);
//							for(int i=0; i<len; i++){
//								sprintf((char *)&send_Buff, " %x,",  buf[i]);
//								
//						//		sprintf((char *)&send_Buff, "crc error\r\n");
//								Write_Uart8((const uint8_t *)send_Buff, strlen((char *)&send_Buff), -1, -1);
//							}
//							sprintf((char *)&send_Buff, ">\r\n");
//							Write_Uart8((const uint8_t *)send_Buff, strlen((char *)&send_Buff), -1, -1);
//							k ++;

						}
			#endif
						//server_pro_send(buf,len);
				//		Write_Uart5((const uint8_t *)"1", 1, -1, -1);
						return data_len+HEAD_LEN+CHECK_NUM_LEN;
					}else{
						return 0;
					}
				}
				return 0;
			}else{
				return-1;
			}
		}
		return 0;
	}
#endif 
	return -1;
}





void Dev_Deconnect_Check(int car_mode){
	Server_Potocal_t *potocal_ctrl = &g_ser_pro_ctrl;
	
//	if(esp_log_timestamp() - potocal_ctrl->link.link_time > 4000){
//		if(potocal_ctrl->link.link_dev != NO_DEV_LINK){
//			if(potocal_ctrl->link.link_dev == BLOCK_LINK){
//				car_stop_all();
//				os_delay(1);
//				
//				ModeMsg msg;
//				msg.cmd_type = 2;
//				msg.cmd = 4;			
//				SendMsgToMode( msg, 0 );
//				setLedManualCtrl(100, 0, 0, false, 0 );	
//			}else if(potocal_ctrl->link.link_dev == APP_LINK){
//				/* APP断开连接，让飞机自动降落 */
//				car_stop_all();
//				
//				ModeMsg msg;
//				msg.cmd_type = 3;
//				msg.cmd = 2;			
//				msg.params[0] = 30;
//				SendMsgToMode( msg, 0 );
//				setLedManualCtrl(100, 0, 0, false, 0 );
//				
//			}else if(potocal_ctrl->link.link_dev == RC_LINK){
//				/* 遥控断开连接，让飞机自动降落 */
//				car_stop_all();
////				sprintf((char *)&send_Buff, "RC_LINK deconnect\r\n");
//				//Write_Uart8((const uint8_t *)send_Buff, strlen((char *)&send_Buff), -1, -1);
//				ModeMsg msg;
//				msg.cmd_type = 2;
//				msg.cmd = 4;			
//				SendMsgToMode( msg, 0 );
//				setLedManualCtrl(100, 0, 0, false, 0 );
//			}
//			/* 断开链接执行一次 */
//			
//			
//			potocal_ctrl->link.link_dev = NO_DEV_LINK;
//		}
//	}else{
//		
//	}

		if(potocal_ctrl->link.link_dev != NO_DEV_LINK){
			if((potocal_ctrl->link.link_dev == BLOCK_LINK) && (esp_log_timestamp() - potocal_ctrl->link.link_time > 4000)){
				car_stop_all();
				os_delay(1);
				
				ModeMsg msg;
				msg.cmd_type = 2;
				msg.cmd = 4;			
				SendMsgToMode( msg, 0 );
				setLedManualCtrl(100, 0, 0, false, 0 );	
				sendLedSignal(LEDSignal_Err1);
				
				potocal_ctrl->link.link_dev = NO_DEV_LINK;
			}else if((potocal_ctrl->link.link_dev == APP_LINK)  && (esp_log_timestamp() - potocal_ctrl->link.link_time > 2000)){
				/* APP断开连接，让飞机自动降落 */
				car_stop_all();
				
				ModeMsg msg;
				msg.cmd_type = 3;
				msg.cmd = 2;			
				msg.params[0] = 30;
				SendMsgToMode( msg, 0 );
				setLedManualCtrl(100, 0, 0, false, 0 );
				
				potocal_ctrl->link.link_dev = NO_DEV_LINK;
			}else if((potocal_ctrl->link.link_dev == RC_LINK) && (esp_log_timestamp() - potocal_ctrl->link.link_time > 2000)){
				/* 遥控断开连接，让飞机自动降落 */
				car_stop_all();
//				sprintf((char *)&send_Buff, "RC_LINK deconnect\r\n");
				//Write_Uart8((const uint8_t *)send_Buff, strlen((char *)&send_Buff), -1, -1);
				ModeMsg msg;
				msg.cmd_type = 2;
				msg.cmd = 4;			
				SendMsgToMode( msg, 0 );
				setLedManualCtrl(100, 0, 0, false, 0 );
				
				potocal_ctrl->link.link_dev = NO_DEV_LINK;
			}
			/* 断开链接执行一次 */
			
		}

}





//void ser_potocol_task(void* arg){
//	uint8_t  car_mode = *((uint8_t*)arg);
//	Server_Potocal_t *potocal_ctrl = &g_ser_pro_ctrl;
//	//小车的通信模式写死为0即可
//	car_mode = 0;
//	if(Ser_Potocal_Init(potocal_ctrl,server_recv_cb,car_mode)<0){
//		vTaskDelete(NULL);
//	}	
//	while(1){
//		vTaskDelay(1);
//		
//		if(potocal_ctrl->link.link_dev!=NO_DEV_LINK){
//			/* 编程台没有连接上时的要做的动作 */
//		}else{
//			/* 有设备连接时要做的动作 */
//		}
//		/* 通信数据接收 */
//		potocal_ctrl->recv_fun();
//		/* 断开连接检测 */
//		Dev_Deconnect_Check(0);
//	}
//}








