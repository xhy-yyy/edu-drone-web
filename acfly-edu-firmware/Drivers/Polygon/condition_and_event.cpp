#include "condition_and_event.hpp"

Continue_Arg_Len_t Continue_Arg_Fun_p = condition_contiune_fun;

cond_and_event_pro_t event_condition_pro_num={
	.loop_start           = 13,
	.loop_cnt_start       = 12,
	.loop_until_start     = 31,
	.loop_end             = 14,    
	.condition_start      = 17,
	.condition_end        = 18,
	.event_start          = 20,
	.event_end            = 21,
};
//portMUX_TYPE cond_and_event_spinlock = portMUX_INITIALIZER_UNLOCKED;// cond_and_event_spinlock

/* 定义一个事件列表头 */
Process_Event_List_t event_list_h;
/*={
	.mem_spinlock=portMUX_INITIALIZER_UNLOCKED,

};*/
/* 定义两个列表头,一个用来做事件的条件处理，一个用来做普通的条件处理 */
Process_Condition_List_t condition_list_h[MAX_CON_LIST_TYPE];/*={
	{.cond_mem_spinlock=portMUX_INITIALIZER_UNLOCKED,},
	{.cond_mem_spinlock=portMUX_INITIALIZER_UNLOCKED,},
};*/
/* 用于存放通用命令的列表 */
Process_Generial_Cmd_t generial_cmd;
Process_Task_Ctrl_t process_task_ctrl[MAX_CON_LIST_TYPE];
//portMUX_TYPE cond_fun_spinlock = portMUX_INITIALIZER_UNLOCKED;








/* 条件判断是否成立的函数 */
static Cond_And_Event_Fun_t Conditon_Fun_Table[CONDITION_TABLE_MAX]={
	/*注意第一个条件是空的*/
	NULL,
	NULL,
	NULL,
	NULL,
	NULL,
	NULL,
	NULL,
};



static Cond_And_Event_Fun_t Event_Fun_Table[MAX_EVENT_TYPE]={
	/*注：第一个事件是空的*/
	NULL,
	NULL,
	NULL,
};





Cond_And_Event_Fun_t *Get_Event_Fun_Tab(){
	return Event_Fun_Table;
}





int condition_contiune_fun(uint8_t *arg){
	return 0;
}


void Set_Condition_Fun_Tab(Cond_And_Event_Fun_t fun, int index){
	if(index > 0 && index < CONDITION_TABLE_MAX){
		Conditon_Fun_Table[index] = fun;
	}
	
}

Cond_And_Event_Fun_t Get_Condition_Fun_Tab(int index){
	if(index > 0 && index < CONDITION_TABLE_MAX){
		return Conditon_Fun_Table[index];
	}else{
		return NULL;
	}
}


void Set_Cond_Event_Pro_Num(cond_and_event_pro_t num){
	event_condition_pro_num = num;

}




void Set_Event_Fun_Table(Cond_And_Event_Fun_t fun,int index){
	if(index > 0 && index < MAX_EVENT_TYPE){
		Event_Fun_Table[index] = fun;
	}
}


void Set_Arg_Len_Fun(Continue_Arg_Len_t fun){
	Continue_Arg_Fun_p = fun;
}



/* 初始化事件链表 */
int Event_List_Head_Init(Process_Event_List_t *list,int capacity){
	if(list==NULL){
		return -1;
	}
	
	/* 分配容量 */
	list->list = (Process_Event_t*)new uint8_t[capacity*sizeof(Process_Event_t)];
	if(list->list == NULL){
		return -2;
	}
	memset(list->list,0,capacity*sizeof(Process_Event_t));
	list->cnt = 0;
	list->list_len = capacity;
	return 0;
}


/* 列表 */
int Event_List_Head_DeInit(Process_Event_List_t *list){
	if(list==NULL){
		return -1;
	}
	/* 释放所有内存 */
	//printf("event list addr = %p\r\n",list->list);
	if(list->list_len > 0){
		delete[](list->list);
		list->list = NULL;
	}
	list->cnt = 0;
	list->list_len = 0;
	return 0;
}



/* 初始化条件列表 */
int Condition_List_Head_Init(Process_Condition_List_t *list,int capacity){
	if(list==NULL){
		return -1;
	}
	//list->cond_mem_spinlock = portMUX_INITIALIZER_UNLOCKED;
	/* 分配容量 */
//	portENTER_CRITICAL(&cond_and_event_spinlock);
	list->list = (Process_Condition_t*)new uint8_t[capacity*sizeof(Process_Condition_t)];
	if(list->list != NULL){
		memset(list->list,0,capacity*sizeof(Process_Condition_t));
	}
//	portEXIT_CRITICAL(&cond_and_event_spinlock);
	
	if(list->list == NULL){
		
		return -2;
	}
	list->cnt = 0;
	list->list_len = capacity;
	return 0;
}



/* 释放所有内存列表 */
int Condition_List_Head_DeInit(Process_Condition_List_t *list){
	if(list == NULL){
		return -1;
	}
	
//	portENTER_CRITICAL(&cond_and_event_spinlock);
	if(list->list_len > 0 ){
		delete[](list->list);
		list->list = NULL;
	}
//	portEXIT_CRITICAL(&cond_and_event_spinlock);
	list->cnt = 0;
	list->list_len = 0;
	return 0;
}



/* 初始化命令列表 */
int Generial_Cmd_Init(Process_Generial_Cmd_t *generial_cmd,int capacity){
	if(generial_cmd == NULL){
		return -1;
	}
	generial_cmd->cmd_buf = (uint8_t *)new uint8_t[sizeof(uint8_t)*capacity];
	if(generial_cmd->cmd_buf==NULL){
		return -2;
	}
	generial_cmd->buf_len = capacity;
	memset(generial_cmd->cmd_buf,0,generial_cmd->buf_len);
	generial_cmd->cmd_len = 0;
	generial_cmd->cnt = 0;
	return 0;
}






int Generial_Cmd_DeInit(Process_Generial_Cmd_t *generial_cmd){
	if(generial_cmd == NULL){
		return -1;
	}
	if(generial_cmd->buf_len>0){
		if(generial_cmd->cmd_buf!=NULL){
			memset(generial_cmd->cmd_buf,0,generial_cmd->buf_len);
		}
		delete[](generial_cmd->cmd_buf);
		generial_cmd->cmd_buf = NULL;
	}
	generial_cmd->buf_len = 0;
	generial_cmd->cmd_len = 0;
	generial_cmd->cnt = 0;
	return 0;
}







/* 获取条件判断的个数 */
int get_condition_num(uint8_t *cmd_list,uint32_t len){
	int contiune_len;
	int cnt=0;
	for(int i=0; i<len; i=i+contiune_len+1){
		contiune_len = Continue_Arg_Fun_p(cmd_list+i);
		if(cmd_list[i] == event_condition_pro_num.condition_start){
			cnt++;
		}
	}
	return cnt;
}




int xunhuan_start_cmd(uint8_t cmd){
	cond_and_event_pro_t *pro_num = &event_condition_pro_num;
	if((cmd == pro_num->loop_cnt_start || cmd == pro_num->loop_start || cmd == pro_num->loop_until_start) ){
		return 1;
	}
	return 0;
}





/* 获取当前层次下，的条件判断起始索引 */
int get_condition_index(uint8_t *cmd_list,uint32_t len,int cmd_cnt,int*loop_cnt,Condition_Index_t* index){
	/* 检查当前列表的条件判断长度 */
	cond_and_event_pro_t *pro_num = &event_condition_pro_num;
	int cond_cnt = 0;
	int contiune_len;
	if(index == NULL){
		return -1;
	}
	for(int i=cmd_cnt; i<len; i=i+contiune_len+1){
		
		contiune_len = Continue_Arg_Fun_p(cmd_list+i);
		/* 只处理当前层 */
		if(cond_cnt == 0 && xunhuan_start_cmd(cmd_list[i])){
			/* 循环开始标志 */
			(*loop_cnt) ++;
		}
		if(cond_cnt == 0 && cmd_list[i] == pro_num->loop_end){
			/* 循环结束标志 */
			(*loop_cnt) --;
		}
		if((*loop_cnt) == 0 && cmd_list[i] == pro_num->condition_start){
			/* 条件判断的开始标志 */
			if(cond_cnt == 0){
				/* 不是嵌套的条件判断开始 */
				for(int j=CONDITION_INFRERED; j<CONDITION_TABLE_MAX;j++){
					if(cmd_list[i+1] == j){
						index->start_index = i;
						index->con_type = cmd_list[i+1];
					}
				}
			}
			cond_cnt ++;
		}
		if((*loop_cnt) == 0 && cmd_list[i] == pro_num->condition_end){
			if(cond_cnt == 1){
				/* 不是嵌套的条件判断结束 */
				index->end_index = i;
				return i+1;
			}
			cond_cnt --;
		}
	}
	return len;
}






/* 抽取条件判断 */
int16_t set_condition_list(uint8_t *cmd_list,uint32_t len,Process_Condition_List_t *condition_list){
	int16_t cond_num = 0;
	int cmd_cnt=0;
	int loop_cnt=0;
	Condition_Index_t index;

	if(condition_list == NULL){
		return 0;
	}
	while(cmd_cnt<len){
		memset(&index,0,sizeof(Condition_Index_t));
		cmd_cnt = get_condition_index(cmd_list,len,cmd_cnt,&loop_cnt,&index);
		if(index.con_type != 0&&index.end_index!=0){
			int condition_len = index.end_index -  index.start_index -3+1;
			if(condition_len>0){
				/* 有条件判断, */
//				portENTER_CRITICAL(&cond_and_event_spinlock);
				condition_list->list[condition_list->cnt].cmd_buf = new uint8_t[condition_len*sizeof(uint8_t)];
				if(condition_list->list[condition_list->cnt].cmd_buf == NULL){
//					portEXIT_CRITICAL(&cond_and_event_spinlock);
					return -2 ;
				}
				condition_list->list[condition_list->cnt].buf_len = condition_len;
				condition_list->cnt ++;
//				portEXIT_CRITICAL(&cond_and_event_spinlock);
				condition_list->list[condition_list->cnt-1].cond_type = index.con_type;
				memcpy(condition_list->list[condition_list->cnt-1].cmd_buf,cmd_list+index.start_index+2, condition_len);
				/* 赋值相应条件的函数 */
				condition_list->list[condition_list->cnt-1].fun = Conditon_Fun_Table[index.con_type];
				cond_num++;
			}
		}
	}
	return cond_num;
}





/* 获取某个条件命令 */
Process_Condition_t *get_condition_from_list(int index,Process_Condition_List_t *condition_list){
	Process_Condition_t *tmp_point = NULL;
	if(condition_list == NULL){
		return NULL;
	}
	if(condition_list->cnt-index>0){
		tmp_point =  &condition_list->list[(condition_list->cnt -1 - index)];
		return tmp_point;
	}
	return NULL;
}






/* 清空条件命令列表 */
int free_condition(Process_Condition_List_t *condition_list){
	if(condition_list == NULL){
		return -1;
	}
//	portENTER_CRITICAL(&cond_and_event_spinlock);
	for(int i=0; i<condition_list->cnt; i++){
		delete[](condition_list->list[i].cmd_buf);
		condition_list->list[i].cond_type = 0;
		condition_list->list[i].cmd_buf = NULL;
		condition_list->list[i].buf_len = 0;
		//
	}
	condition_list->cnt = 0;
//	portEXIT_CRITICAL(&cond_and_event_spinlock);
	return 0;
}







/* 清空条件命令列表 */
int free_single_condition(Process_Condition_List_t *condition_list){
	if(condition_list == NULL){
		return -1;
	}
//	portENTER_CRITICAL(&cond_and_event_spinlock);
	if(condition_list->cnt>0){
		condition_list->cnt--;
		delete[](condition_list->list[condition_list->cnt].cmd_buf);
		condition_list->list[condition_list->cnt].cond_type = 0;
		condition_list->list[condition_list->cnt].cmd_buf = NULL;
		condition_list->list[condition_list->cnt].buf_len = 0;
	}
//	portEXIT_CRITICAL(&cond_and_event_spinlock);
	return 0;
}






/* 指令中判断事件的个数 */
int Get_Cmd_Event_Num(uint8_t *cmd_list,uint32_t len){
	cond_and_event_pro_t *pro_num = &event_condition_pro_num;
	int cnt=0;
	int contiune_len = 0;
	for(int i=0; i<len; i=i+contiune_len+1){
		//contiune_len = protocal_cmd_arg_len(cmd_list[i]);
		contiune_len = Continue_Arg_Fun_p(cmd_list+i);
		if(cmd_list[i]==pro_num->event_start){
			cnt ++;
		}
	}
	return cnt;
}






/* 抽取事件指令单独处理 */
int Get_Event_Index(uint8_t *cmd_list,uint32_t len,int *cnt,Event_Index_t *index){
	int start_flag = 0;
	int contiune_len;
	cond_and_event_pro_t *pro_num = &event_condition_pro_num;
	for(int i=*cnt; i<len; i=i+contiune_len+1){
		//contiune_len = protocal_cmd_arg_len(cmd_list[i]);
		contiune_len = Continue_Arg_Fun_p(cmd_list+i);
		if(cmd_list[i] == pro_num->event_start){
			/* 事件的起始 */
			
			start_flag = 1;
			index->start_index = i;
			index->event_type = cmd_list[i+1];
		}
		if(cmd_list[i]==pro_num->event_end && start_flag ==1 ){
			index->end_index = i;
			*cnt = i+1;
			return 1;
		}
	}
	return 0;
}







/* 抽取条件判断 */
int set_event_list(uint8_t *cmd_list,uint32_t len,Process_Event_List_t *event_list){
	int cmd_cnt=0;
	//int loop_cnt=0;
	Event_Index_t index;
	int ret = 0;
	if(event_list == NULL){
		return 0;
	}
	while(cmd_cnt<len){
		memset(&index,0,sizeof(Event_Index_t));
		ret = Get_Event_Index(cmd_list,len,&cmd_cnt,&index);
		if(ret==1 && index.event_type != 0&&index.end_index!=0){
			int condition_len = index.end_index -  index.start_index -3+1;
			//printf("condition_len = %d\r\n",condition_len);
			if(condition_len>0){
				/* 有条件判断, */
//				portENTER_CRITICAL(&cond_and_event_spinlock);
				event_list->list[event_list->cnt].cmd_buf = new uint8_t[condition_len*sizeof(uint8_t)];
				if(event_list->list[event_list->cnt].cmd_buf == NULL){
//					portEXIT_CRITICAL(&cond_and_event_spinlock);
					return -2 ;
				}
				event_list->list[event_list->cnt].buf_len = condition_len;
				event_list->cnt ++;
				
				event_list->list[event_list->cnt-1].event_type = index.event_type;
				memcpy(event_list->list[event_list->cnt-1].cmd_buf,cmd_list+index.start_index+2, condition_len);
				/* 赋值相应条件的函数 */
				event_list->list[event_list->cnt-1].fun = Event_Fun_Table[index.event_type];
//				portEXIT_CRITICAL(&cond_and_event_spinlock);
			}
		}else{
			break;
		}
	}
	/* 返回cmd_list索引,用于事件和普通指令分离 */
	return  cmd_cnt;
	//return cond_num;
}








/* 获取某个条件命令 */
Process_Event_t *get_event_from_list(int index,Process_Event_List_t *event_list){
	Process_Event_t *tmp_point = NULL;
	if(event_list == NULL){
		return NULL;
	}
	if(event_list->cnt-index>0){
		tmp_point =  &event_list->list[(event_list->cnt -1 - index)];
		return tmp_point;
	}
	return NULL;
}






/* 清空条件命令列表 */
int free_event(Process_Event_List_t *event_list){
	if(event_list == NULL){
		return -1;
	}
	//printf("event_list->cnt = %d\r\n",event_list->cnt);
	//for(int j=0; j<event_list->cnt; j++){
	//	if(event_list->list[j].cmd_buf !=NULL){
	//		printf("event cmd buf addr = 0x%x\r\n",(uint32_t)(event_list->list[j].cmd_buf));
	//	}
	//}
//	portENTER_CRITICAL(&cond_and_event_spinlock);
	for(int i=0; i<event_list->cnt; i++){
		delete[](event_list->list[i].cmd_buf);
		event_list->list[i].event_type = 0;
		event_list->list[i].cmd_buf = NULL;
		event_list->list[i].buf_len = 0;
	}
	event_list->cnt = 0;
//	portEXIT_CRITICAL(&cond_and_event_spinlock);
	return 0;
}







void Get_Generial_Cmd(uint8_t *cmd_list,uint32_t len,Process_Generial_Cmd_t *generial_cmd){
	if(cmd_list != NULL && len>0 && generial_cmd!=NULL){
		memcpy(generial_cmd->cmd_buf,cmd_list,len);
		generial_cmd->cmd_len = len;
		generial_cmd->cnt = 0;
	}
}





/* 查询当前层是否有该条件判断 */
int check_current_level_condition(Process_Condition_List_t *condition_list,uint8_t cond_type,int cond_num){
	for(int i=0; i<cond_num; i++){
		Process_Condition_t *condition = get_condition_from_list(i,condition_list);
		if(condition!=NULL){
			if(condition->cond_type == cond_type){
				return 1;
			}
		}
	}
	return 0;
}






/* 获取当前条件判断的长度 */
int get_condition_cmd_len(Process_Condition_List_t *condition_list,uint8_t cond_type,int cond_num){
	for(int i=0; i<cond_num; i++){
		Process_Condition_t *condition = get_condition_from_list(i,condition_list);
		if(condition!=NULL){
			if(condition->cond_type == cond_type){
				return condition->buf_len;
			}
		}
	}
	return 0;
}



/* 获取循环的长度 */
int get_cmd_loop_end(uint8_t *cmd_buf,int buf_len){
	cond_and_event_pro_t *pro_num = &event_condition_pro_num;
	int match_cnt = 0;
	int cnt = -1;
	int contiune_len;
	for(int i=0; i<buf_len; i=i+contiune_len+1){
		//contiune_len = protocal_cmd_arg_len(cmd_buf[i]);
		contiune_len = Continue_Arg_Fun_p(cmd_buf+i);
		if(cmd_buf[i] == pro_num->loop_cnt_start || cmd_buf[i] == pro_num->loop_start){
			match_cnt ++;
		}
		if(cmd_buf[i] == pro_num->loop_end){
			if(match_cnt==0){
				cnt = i;
				break;
			}else{
				match_cnt --;
			}
		}
	}
	return cnt;
}




int get_cmd_condition_end(uint8_t *cmd_buf,int buf_len){
	cond_and_event_pro_t *pro_num = &event_condition_pro_num;
	int match_cnt = 0;
	int cnt = -1;
	int contiune_len;
	for(int i=0; i<buf_len; i=i+contiune_len+1){
		contiune_len = Continue_Arg_Fun_p(cmd_buf+i);
		if(cmd_buf[i] == pro_num->condition_start){
			match_cnt ++;
		}
		if(cmd_buf[i] == pro_num->condition_end){
			if(match_cnt==0){
				cnt = i;
				break;
			}else{
				match_cnt --;
			}
		}
	}
	return cnt;
}






