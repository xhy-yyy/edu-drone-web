#ifndef CONDITION_AND_EVENT_H
#define CONDITION_AND_EVENT_H
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "polygon.hpp"
#include "FreeRTOS.h"
#include "task.h"


typedef int (*Cond_And_Event_Fun_t)(void*);
typedef int (*Continue_Arg_Len_t)(uint8_t*);

/* 用来表示条件和事件的起始和结束的协议数字 */
typedef struct{
	uint8_t loop_start;       //  死循环起始
	uint8_t loop_cnt_start;   //  带次数循环起始
	uint8_t loop_until_start;   //  循环直到
	uint8_t loop_end;         //  死循环结束
	uint8_t condition_start;  //  条件判断起始
	uint8_t condition_end;    //  条件判断结束
	uint8_t event_start;      //  事件起始
	uint8_t event_end;        //  事件结束
}cond_and_event_pro_t;



typedef enum {
	PROCESS_EVENT_NULL = 0,
	P0_H_TO_L,
	P0_L_TO_H,
	P1_H_TO_L,
	P1_L_TO_H,
	P2_H_TO_L,
	P2_L_TO_H,
	P3_H_TO_L,
	P3_L_TO_H,
	P4_H_TO_L,
	P4_L_TO_H,
	P5_H_TO_L,
	P5_L_TO_H,
	P6_H_TO_L,
	P6_L_TO_H,
	P7_H_TO_L,
	P7_L_TO_H,
	P8_H_TO_L,
	P8_L_TO_H,
	P9_H_TO_L,
	P9_L_TO_H,
	P10_H_TO_L,
	P10_L_TO_H,
	P11_H_TO_L,
	P11_L_TO_H,
	BTN_A_PRESS,
	BTN_A_LOOSEN,
	BTN_B_PRESS,
	BTN_B_LOOSEN,
	MAX_EVENT_TYPE,
}Process_Even_Type;


enum Condition_List_Type{
	GENERIAL_LIST_TYPE=0,
	EVENT_LIST_TYPE,
	MAX_CON_LIST_TYPE,
};




enum Condition_ALL_Table{
	CONDITION_NULL = 0,
	CONDITION_INFRERED = 1,
	CONDITION_IMU ,
	CONDITION_R_COLOR,
	CONDITION_G_COLOR,
	CONDITION_B_COLOR,
	CONDITION_MIC ,   /* 判断麦克风 */
	CONDITION_TABLE_MAX,
};

 




typedef struct {
	/* 执行的指令 */
	uint8_t *cmd_buf;
	/* 指令的长度 */
	uint32_t buf_len;
	/* 条件判断的接口函数 */
	Cond_And_Event_Fun_t fun;
	/* 条件判断的参数 */
	void *fun_arg;
	/* 条件判断的类型 */
	int cond_type;
}Process_Condition_t;



typedef struct {
	Process_Condition_t *list;
	/* 用于内存管理的锁 */
	//portMUX_TYPE cond_mem_spinlock;
	int list_len;
	int cnt;
}Process_Condition_List_t;






typedef struct {
	/* 执行的指令 */
	uint8_t *cmd_buf;
	/* 指令的长度 */
	uint32_t buf_len;
	/* 条件判断的接口函数 */
	Cond_And_Event_Fun_t fun;
	/* 条件判断的参数 */
	void *fun_arg;
	int  event_type;
}Process_Event_t;





typedef struct {
	Process_Event_t *list;
	//portMUX_TYPE mem_spinlock;
	int list_len;
	int cnt;
}Process_Event_List_t;



typedef struct{
	uint8_t *cmd_buf;
	/* 指令的长度 */
	int buf_len; 
	int cmd_len;
	int cnt;
}Process_Generial_Cmd_t;





typedef struct{
	/* 条件的开始索引 */
	int16_t start_index;
	/* 条件的结束索引 */
	int16_t end_index;
	/* 条件判断的类型 */
	int8_t con_type;
}Condition_Index_t;



typedef struct{
	/* 条件的开始索引 */
	int16_t start_index;
	/* 条件的结束索引 */
	int16_t end_index;
	/* 条件判断的类型 */
	int8_t event_type;
}Event_Index_t;




typedef struct{
	int8_t create_flag;
	TaskHandle_t task_handle;
}Process_Task_Ctrl_t;



int  event_test_fun(void *arg);
int  event_test_fun1(void *arg);
int  condition_test_fun1(void *arg);
int  condition_test_fun(void *arg);






extern Process_Event_List_t event_list_h;
extern Process_Condition_List_t condition_list_h[MAX_CON_LIST_TYPE];
extern Process_Generial_Cmd_t generial_cmd;
extern Process_Task_Ctrl_t process_task_ctrl[MAX_CON_LIST_TYPE];


void Set_Cond_Event_Pro_Num(cond_and_event_pro_t num);

int condition_contiune_fun(uint8_t *arg);
Cond_And_Event_Fun_t *Get_Event_Fun_Tab();
void Set_Arg_Len_Fun(Continue_Arg_Len_t fun);
void Set_Condition_Fun_Tab(Cond_And_Event_Fun_t fun, int index);
Cond_And_Event_Fun_t Get_Condition_Fun_Tab(int index);

void Set_Event_Fun_Table(Cond_And_Event_Fun_t fun,int index);

int Event_List_Head_Init(Process_Event_List_t *list,int capacity);
int Event_List_Head_DeInit(Process_Event_List_t *list);
int Condition_List_Head_Init(Process_Condition_List_t *list,int capacity);
int Condition_List_Head_DeInit(Process_Condition_List_t *list);
int Generial_Cmd_Init(Process_Generial_Cmd_t *generial_cmd,int capacity);
int Generial_Cmd_DeInit(Process_Generial_Cmd_t *generial_cmd);





int get_condition_num(uint8_t *cmd_list,uint32_t len);
int get_condition_index(uint8_t *cmd_list,uint32_t len,int cmd_cnt,int*loop_cnt,Condition_Index_t* index);
int16_t set_condition_list(uint8_t *cmd_list,uint32_t len,Process_Condition_List_t *condition_list);
Process_Condition_t *get_condition_from_list(int index,Process_Condition_List_t *condition_list);
int free_condition(Process_Condition_List_t *condition_list);
int free_single_condition(Process_Condition_List_t *condition_list);
int Get_Cmd_Event_Num(uint8_t *cmd_list,uint32_t len);
int Get_Event_Index(uint8_t *cmd_list,uint32_t len,int *cnt,Event_Index_t *index);
int set_event_list(uint8_t *cmd_list,uint32_t len,Process_Event_List_t *event_list);
Process_Event_t *get_event_from_list(int index,Process_Event_List_t *event_list);
int free_event(Process_Event_List_t *event_list);
void Get_Generial_Cmd(uint8_t *cmd_list,uint32_t len,Process_Generial_Cmd_t *generial_cmd);
int check_current_level_condition(Process_Condition_List_t *condition_list,uint8_t cond_type,int cond_num);
int get_condition_cmd_len(Process_Condition_List_t *condition_list,uint8_t cond_type,int cond_num);
int get_cmd_loop_end(uint8_t *cmd_buf,int buf_len);
int get_cmd_condition_end(uint8_t *cmd_buf,int buf_len);






#endif



